---
description: Start the Vault cluster (compose up + wait for health on 8201-8203).
agent: build
---

# Up

Run `make up` from the repo root and confirm the cluster is healthy
(`curl -sk https://127.0.0.1:8201/v1/sys/health` shows `initialized:true` and
`sealed:false`).
