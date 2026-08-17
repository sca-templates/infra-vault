---
description: Show the status of the Vault cluster containers.
agent: build
---

# PS

The vault Makefile has no `ps` target (unlike siblings), so query compose
directly from the repo root:

```sh
docker compose -f vault-deploy/vault.compose.yml ps
```

Report the container states (`prod-vault-1/2/3`).
