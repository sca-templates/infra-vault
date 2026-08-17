# Vault — Architecture

> Local 3-node HashiCorp Vault **Raft** cluster with **AppRole** authentication, KV v2 secrets and self-signed TLS. API on `https://127.0.0.1:8201` (loopback only).

## Overview

The Vault stack is a Docker Compose deployment inside `aws/vault/`, started
locally with `make dev`. Three Vault server containers (`prod-vault-1/2/3`)
form an integrated-storage Raft cluster: the elected leader serves the API on
`127.0.0.1:8201` while the other nodes replicate and can take over on failure.
Vault is the secrets source for the sibling services in the `aws/` monorepo.

## Components

| Node    | Container    | Host port  | Image                 | Purpose                                   |
| ------- | ------------ | ---------- | --------------------- | ----------------------------------------- |
| vault-1 | `prod-vault-1` | `127.0.0.1:8201` | `hashicorp/vault:1.21` | API + Raft (leader auto-elected)          |
| vault-2 | `prod-vault-2` | `127.0.0.1:8202` | `hashicorp/vault:1.21` | Raft voter                                |
| vault-3 | `prod-vault-3` | `127.0.0.1:8203` | `hashicorp/vault:1.21` | Raft voter                                |

## Raft

- **Integrated storage** (`storage "raft"`, path `/vault/data` per node) backed
  by the named volumes `vault-N-data`. No external Consul/backend required.
- **Joining**: each `vault-deploy/hcl/vault-N.hcl` lists the other two nodes as
  `retry_join { leader_api_addr = "https://prod-vault-N:8200" ... }` — the
  cluster self-forms on first boot.
- **Failover**: the remaining nodes hold the quorum (3 nodes, majority 2);
  when the leader dies one voter is promoted automatically. `make validate`
  shows the current peers via `sys/storage/raft/configuration`.
- **Snapshots**: `make snapshot` saves a Raft snapshot to `data/snapshots/`
  (30-day retention). Telemetry exposes `/v1/sys/metrics` for Prometheus
  (`telemetry { prometheus_retention_time = "24h" }`).

## Networking

- Nodes join the shared Docker bridge **`vault-network`**
  (`shared-deploy/cluster-env.yml`, subnet `192.168.42.128/25`, included from
  the compose file) and reach each other by container name on port `8200`
  (`prod-vault-N:8200`).
- **Published ports bind to loopback only** (`127.0.0.1:8201`–`8203`) — nothing
  is exposed on the LAN. Sibling services and host scripts reach Vault at
  `https://127.0.0.1:8201` with `VAULT_SKIP_VERIFY=true`.
- **mTLS** between Raft nodes: the self-signed CA (`ca.pem`) is configured as
  `tls_client_ca_file` and the node cert/key are used as client certs in each
  `retry_join` block.

## Secrets model

- **KV v2** is mounted at `secret/`; versioned data lives at
  `secret/data/<service>/<env>` (default `secret/<service>/dev`).
- **AppRole** auth: each service gets `role_id` (public) + `secret_id`
  (secret). Login returns a short-lived token (TTL `1h`, max `24h`) that the
  service renews. Roles are registered per service with a **minimal read
  policy** (`--read-policy`: explicit `secret/data/<path>/*` paths plus
  `sys/metrics` + `sys/health`).
- **Paths in use**: `secret/postgres-app/dev`, `secret/redis/dev`,
  `secret/kafka/dev`, `secret/consul/dev`, `secret/grafana/dev`;
  prometheus uses a read-only AppRole over `postgres-app/*,redis/*`.
  `secret/api-template/dev` is legacy (migration only).
- Credentials live in `data/secrets/` (gitignored, `chmod 600`); each sibling
  keeps its own copy under `.secrets/` (gitignored).

## Sealing

- Nodes start **sealed** (encrypted at rest). **Shamir** seal (dev): 5 unseal
  keys, threshold 3 — `make init` writes them to `data/secrets/` and
  `make unseal` applies them to all 3 nodes. Set `GPG_RECIPIENT` to encrypt the
  keys at init.
- Production uses the **`awskms`** seal (no manual keys).

## Production reference

The local stack mirrors the production deployment driven by this repo's
workflows (`.github/workflows/{deploy,rotate,snapshot}.yml`): Terraform +
Ansible provision EC2 and run the Vault setup scripts over SSM. Differences:
`awskms` seal, real CA/ACME PCA TLS, `api_addr`/`cluster_addr` set to private
EC2/ALB addresses, Vault runs as a binary (no Docker), and AppRole
`role_id`/`secret_id` are delivered via SSM Parameter Store or Vault Agent.

## Related

- [README.md](../README.md) — commands, stack lifecycle and troubleshooting.
- Vault note: [04-infrastructure/vault.md (sca-docs)](https://github.com/sca-node-template/sca-docs/blob/main/04-infrastructure/vault.md).
