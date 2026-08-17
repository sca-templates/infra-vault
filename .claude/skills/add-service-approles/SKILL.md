---
name: add-service-approles
description: Register a new service AppRole in the local Vault. Use when the user asks to add a service to Vault, create an AppRole role, generate role_id/secret_id, or grant a service read access to specific secret paths via --read-policy.
---

# Add a service AppRole

Per-service roles are registered with `scripts/add-service.sh`, which writes
`role_id` + `secret_id` to
`data/secrets/approle-<name>-roleid.txt` / `approle-<name>-secretid.txt`
(`chmod 600`). The sibling repo copies them into its own `.secrets/`.

## Steps

1. Minimal viable role — read access to explicit paths only:

   ```sh
   bash scripts/add-service.sh <name> "" \
     --read-policy "secret/data/postgres-app/*,secret/data/redis/*"
   ```

   `--read-policy` also grants `sys/metrics` and `sys/health` and creates a
   `<name>-read` policy attached to the role.

2. Or through the Makefile (create-policy variant):
   `make add-service NAME=<name> POLICIES=<name>,kv-writer CREATE_POLICY=1`

3. Prefer `--read-policy` over the broad `kv-reader` (read+list on ALL
   `secret/data/*`) whenever the paths are known.

4. Verify with an AppRole login:

   ```sh
   curl -sk -X POST -d '{"role_id":"<roleid>","secret_id":"<secretid>"}' \
     https://127.0.0.1:8201/v1/auth/approle/login
   ```

5. Model the flow in the sibling's own `scripts/vault-secrets.sh`
   (idempotent, `FORCE=1` to overwrite) instead of calling `add-service.sh`
   ad hoc.

6. Run `make validate` and open a PR with the checklist from the template.
