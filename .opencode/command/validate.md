---
description: Run the full Vault validation (health per node + Raft peers).
agent: build
---

# Validate

Run `make validate` from the repo root and report the result (needs the
cluster up and unsealed). If a check fails, isolate it with the individual
commands in the `vault-lifecycle` skill, fix it, then re-run `make validate`.
