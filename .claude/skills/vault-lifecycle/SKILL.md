---
name: vault-lifecycle
description: Start, stop and troubleshoot the local Vault cluster. Use when the user asks to make up/down/dev, check health or Raft peers, unseal the cluster, or fix a sealed node, a re-init token change or a sibling service that cannot reach Vault.
---

# Vault lifecycle

- `make dev` — all-in-one local bootstrap: `certs` + `up` + `init` + `unseal`
  then `approles`
- `make up` — start the 3-node cluster and wait for health on 8201/8202/8203
- `make down` — stop and remove containers
- `make init` / `make unseal` — initialize Vault (Shamir 5/3) / unseal all 3 nodes
- `make validate` — health per node + Raft peers
- `make snapshot` — Raft snapshot to `data/snapshots/`
- `make logs` / `make shell` — follow logs / open a shell in `prod-vault-1`
- `make clean` — `down -v` + remove `data/` and `logs/` (destructive)

## Health checks

- `curl -sk https://127.0.0.1:8201/v1/sys/health` — expect `initialized: true`,
  `sealed: false`
- `make validate` — per-node health + `sys/storage/raft/configuration` peers

## Troubleshooting

- Vault starts **sealed**: run `make unseal` (needs `data/secrets/unseal-keys.txt`).
- After `make clean` the cluster is re-initialized and the root token changes:
  every sibling that mounts it (e.g. prometheus `/etc/prometheus/vault-token`)
  must re-run its own `vault-secrets` / `make up` flow.
- Containers are `prod-vault-1/2/3`; compose project name is `prod`.
- All nodes publish on loopback only (`127.0.0.1:8201`–`8203`); siblings reach
  Vault at `https://127.0.0.1:8201` with `VAULT_SKIP_VERIFY=true`.
