---
name: vault-secrets
description: Read or write secrets in the local Vault KV store. Use when the user asks to write, read or rotate secrets for a service (secret/<service>/dev), generate a .env from Vault, or touch the postgres-app, redis, kafka, consul or grafana secret paths.
---

# Vault secrets

KV v2 is mounted at `secret/`; versioned data lives at
`secret/data/<service>/<env>` (default `VAULT_ENV=dev`). Every sibling service
owns its own path and writes it through its own `scripts/vault-secrets.sh`
(idempotent) — prefer that over hand-editing a service's secrets from here.

## Paths in use

| Service    | Path                    | Written by                        |
| ---------- | ----------------------- | --------------------------------- |
| postgres-app | `secret/postgres-app/dev` | `aws/scripts/bootstrap-secrets.sh` |
| redis      | `secret/redis/dev`      | `aws/scripts/bootstrap-secrets.sh` |
| kafka      | `secret/kafka/dev`      | `kafka/` `vault-secrets`           |
| consul     | `secret/consul/dev`     | `consul/` `vault-secrets`          |
| grafana    | `secret/grafana/dev`    | `grafana/` `vault-secrets`         |
| prometheus | reads postgres-app + redis | prometheus read-only AppRole    |

`secret/api-template/dev` is **legacy** (migration only).

## Steps

1. Write secrets:
   `make write-secrets NAME=redis SECRETS="password=abc port=6379"` or
   `make write-secrets NAME=postgres-app SECRETS="--file /path/to/file.env"`.
2. Read secrets: `make shell` then `vault kv get secret/redis/dev`, or
   `curl -sk -H "X-Vault-Token: $(cat data/secrets/root-token.txt)" \
   https://127.0.0.1:8201/v1/secret/data/redis/dev`.
3. `make write-secrets` uses the root token from `data/secrets/root-token.txt`;
   it is idempotent (KV v2 versions each write).
4. Rotation: re-run the owning sibling's `make vault-secrets FORCE=1`
   (regenerates the secret), or rotate only the Secret ID with
   `vault write -f auth/approle/role/<name>/secret-id`.
5. AppRoles should use `--read-policy` with explicit paths — see the
   `add-service-approles` skill.
