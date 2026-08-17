# vault — 3-node HashiCorp Vault cluster + AppRole

Local 3-node HashiCorp Vault **Raft** cluster with **AppRole** authentication
for services, self-signed TLS and a single-command `make dev`. The cluster is
the secrets source for the `aws/` monorepo: sibling services
(`postgres-app`, `redis`, `kafka`, `consul`, `grafana`, `prometheus`) register
their own AppRole and read their secrets from KV. All nodes publish on the
host **loopback only** — nothing is exposed on the LAN.

| Node    | Container    | Published port  | Role |
| ------- | ------------ | --------------- | ---- |
| vault-1 | `prod-vault-1` | `127.0.0.1:8201` | Raft (leader elected automatically) |
| vault-2 | `prod-vault-2` | `127.0.0.1:8202` | Raft |
| vault-3 | `prod-vault-3` | `127.0.0.1:8203` | Raft |

## Quick Start (local)

```bash
# 1. First time only: copy the environment template
cp .env.example .env

# 2. All-in-one: certs + up + init + unseal + approles
make dev

# 3. Verify health + Raft peers
make validate
```

Optional: encrypt the unseal keys with GPG on init:

```bash
GPG_RECIPIENT=you@example.com make dev
```

On subsequent starts `make up && make unseal` is enough (or re-run `make dev`,
it is idempotent).

## Commands

| Command                                    | Description                                                                 |
| ------------------------------------------ | --------------------------------------------------------------------------- |
| `make dev`                                 | One-shot local bootstrap: `certs` + `up` + `init` + `unseal` + `approles`    |
| `make certs`                               | Generate the self-signed CA + server certs (openssl)                         |
| `make up` / `make down`                    | Start / stop the 3-node cluster (waits for health on 8201–8203)              |
| `make init` / `make unseal`                | Initialize Vault (Shamir 5/3) / unseal all 3 nodes                           |
| `make validate`                            | Health check per node + Raft peers (`sys/storage/raft/configuration`)        |
| `make approles`                            | Base AppRole setup (`admin` + per-service roles + policies)                 |
| `make add-service NAME=…`                  | Register a service AppRole (role_id + secret_id)                             |
| `make write-secrets NAME=… SECRETS="…"`    | Write KV v2 secrets to `secret/<name>/<env>`                                 |
| `make snapshot`                            | Take a Raft snapshot into `data/snapshots/` (30-day retention)               |
| `make logs` / `make shell`                 | Follow all node logs / open a shell in `prod-vault-1`                        |
| `make clean`                               | `down -v` + remove `data/` and `logs/` (destructive)                         |

Key variables: `VAULT_ADDR` (default `https://127.0.0.1:8201`),
`VAULT_ENV` (default `dev`), `GPG_RECIPIENT`, `UNSEAL_THRESHOLD`/`UNSEAL_TOTAL`
(3 of 5). `VAULT_ADDR` and `VAULT_ENV` are read by sibling services and the
root orchestrator (`aws/scripts/bootstrap-secrets.sh`) — keep them aligned in
`.env`.

## Secrets model

- KV v2 mounted at `secret/`; data lives at `secret/data/<service>/<env>`
  (default `secret/<service>/dev`).
- Each service authenticates with an **AppRole** (`role_id` + `secret_id`) and
  receives a short-lived token (TTL `1h`, max `24h`).
- Per-service secrets are owned by each sibling repo and written by its own
  `scripts/vault-secrets.sh` (idempotent): `secret/postgres-app/dev`,
  `secret/redis/dev`, `secret/kafka/dev`, `secret/consul/dev`,
  `secret/grafana/dev`. `aws/scripts/bootstrap-secrets.sh` bootstraps
  postgres-app and redis. Prometheus registers a **read-only** AppRole
  (`--read-policy` over `postgres-app/*,redis/*`) and stores no secrets.
- `secret/api-template/dev` is **legacy** — kept for migration only.
- Unseal keys, root token and AppRole credentials live in `data/secrets/`
  (gitignored, `chmod 600`); sibling `.secrets/` copies are gitignored too.

## Registering a service

```bash
# Minimal read access to explicit paths only (preferred)
bash scripts/add-service.sh <name> "" --read-policy "secret/data/<name>/*"

# Or through the Makefile (creates a <name> policy + KV access)
make add-service NAME=<name> POLICIES=<name>,kv-writer CREATE_POLICY=1 FORCE=1
```

This writes `data/secrets/approle-<name>-roleid.txt` and
`approle-<name>-secretid.txt`. Store service secrets with:

```bash
make write-secrets NAME=<name> SECRETS="password=abc port=6379"
# or from a file
make write-secrets NAME=<name> SECRETS="--file /tmp/<name>.env"
```

## How a service authenticates at startup

1. Login: `POST /v1/auth/approle/login` with `role_id` + `secret_id` → token.
2. Read secrets: `GET /v1/secret/data/<service>/<env>` (KV v2 → `.data.data`).
3. Renew the token before it expires (`vault token renew-self`).

## Security

- Nodes start **sealed** (encrypted at rest). **Shamir** seal: 5 unseal keys,
  threshold 3 (dev); `awskms` in production.
- TLS: self-signed CA + server cert in `vault-deploy/local-config/certs/`;
  mTLS between Raft nodes. Clients use `VAULT_SKIP_VERIFY=true` (dev).
- Credentials never live in the repo: `data/`, `logs/`, `.secrets/` and the
  generated keys are gitignored.

## Troubleshooting

| Symptom                                  | Probable cause                    | Fix                                      |
| ---------------------------------------- | --------------------------------- | ---------------------------------------- |
| `SSL connect error` / certs missing      | Certs not generated               | `make certs` (or `make dev`)             |
| `AppRole login failed`                   | Vault is sealed                   | `make unseal`                            |
| `Root token not found`                   | Fresh clone, not yet initialized  | `make dev` / `make init`                 |
| `Role already exists`                    | Service already registered        | `FORCE=1 make add-service …`             |
| Sibling can't read its secret            | Token changed after a re-init     | Re-run the sibling's `make vault-secrets`|
| Raft cluster slow to form (~10s)         | Nodes joining on first boot       | Normal — wait and re-check               |
| `make validate` reports a node sealed    | Partial unseal                    | `make unseal`                            |

## Structure

```text
├── Makefile                     # orchestrator (make dev = one-shot local)
├── .env.example                 # non-secret vars and ports
├── scripts/                     # certs, init/unseal, validate, approles, add-service, write-secrets, snapshot
├── vault-deploy/                # compose, Dockerfile, hcl configs, certs
│   ├── vault.compose.yml        # 3 nodes on 127.0.0.1:8201–8203 (loopback only)
│   ├── hcl/vault-{1,2,3}.hcl    # Raft + TLS per node
│   └── local-config/certs/      # self-signed TLS (gitignored)
├── shared-deploy/cluster-env.yml# shared vault-network
├── docs/                        # architecture
└── .claude/skills/ + .opencode/ # agent skills and commands
```

## Production (EC2)

The local stack mirrors the production reference driven by the existing
workflows (`.github/workflows/deploy|rotate|snapshot.yml`): Terraform +
Ansible provision EC2, Vault scripts run via SSM. Key differences:
`awskms` seal, real CA/ACME PCA TLS, private EC2/ALB addresses, no Docker
(binary runs on EC2), and AppRole `role_id`/`secret_id` delivered via SSM
Parameter Store or Vault Agent.
