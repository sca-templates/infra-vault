# Vault — Service Guide

HashiCorp Vault secrets for the local `aws/` monorepo. Follow the sibling
patterns exactly (`kafka/`, `consul/`, `prometheus/`, `grafana/`) — this repo
is a copy-paste evolution of them.

## Ecosystem documentation (sca-docs)

The ecosystem docs live in the
[sca-docs](https://github.com/sca-node-template/sca-docs) repository — the
single source of truth for ecosystem topology and conventions. Consult it
before writing or editing anything about topology, ports, networks, or
conventions. Principle: **one fact, one place** — depth lives in this repo,
topology/maps in the vault, pointers in READMEs.

- [04-infrastructure/INDEX.md](https://github.com/sca-node-template/sca-docs/blob/main/04-infrastructure/INDEX.md) — infrastructure catalog
- [00-ecosystem/conventions.md](https://github.com/sca-node-template/sca-docs/blob/main/00-ecosystem/conventions.md) — naming, links, catalogs
- [00-ecosystem/HOME.md](https://github.com/sca-node-template/sca-docs/blob/main/00-ecosystem/HOME.md) — vault entry point
- [README.md](https://github.com/sca-node-template/sca-docs/blob/main/README.md) — ecosystem vision + repository map
- [03-connections-map/connection-map.md](https://github.com/sca-node-template/sca-docs/blob/main/03-connections-map/connection-map.md) — ecosystem graph
- [99-glossary/INDEX.md](https://github.com/sca-node-template/sca-docs/blob/main/99-glossary/INDEX.md) — ubiquitous language
- [CONTRIBUTING.md](https://github.com/sca-node-template/sca-docs/blob/main/CONTRIBUTING.md) — vault conventions and definition of done

Fetch them via the web, the GitHub API/MCP, or the raw URLs
(`https://raw.githubusercontent.com/sca-node-template/sca-docs/main/<path>`).
Do not rely on a local checkout of `sca-docs`.

Keep the vault in sync: if a change materially alters this component (ports,
secret paths, networks, seal), update the corresponding vault note and open
a PR in `sca-docs` — or flag it in this repo's PR.

## Project

3-node HashiCorp Vault **Raft** cluster (`hashicorp/vault:1.21`) with AppRole
service-to-service auth and KV v2 secrets for the local `aws/` monorepo.
All nodes publish on the loopback only (`127.0.0.1:8201`–`8203`); TLS is
self-signed (`vault-deploy/local-config/certs/`). Vault is the secrets source
for the sibling services (`postgres-app`, `redis`, `kafka`, `consul`,
`grafana`, `prometheus`). Production reference (same stack): the
`terraform-template` / `ansible-template` repos driven by this repo's
`deploy/validate/rotate/snapshot` workflows. Full spec: the canonical note in
the sca-docs vault ([infrastructure catalog](https://github.com/sca-node-template/sca-docs/blob/main/04-infrastructure/INDEX.md)).

## Layout

- `Makefile` — targets: `help certs up down init unseal dev validate approles
  add-service write-secrets snapshot logs shell clean` (idempotent).
- `scripts/` — `generate-certs.sh`, `init-unseal.sh`, `validate.sh`,
  `setup-approles.sh`, `add-service.sh`, `write-secrets.sh`, `snapshot.sh`.
- `vault-deploy/` — `vault.compose.yml` (3 nodes on `127.0.0.1:8201`–`8203`),
  `vault.Dockerfile` (`hashicorp/vault:1.21` + certs), `vault.env`,
  `hcl/vault-{1,2,3}.hcl` (Raft `retry_join` + TLS + `telemetry`),
  `local-config/certs/` (gitignored).
- `shared-deploy/cluster-env.yml` — shared `vault-network` bridge
  (`192.168.42.128/25`), included from the compose file.
- `.env.example` — non-secret vars; `.env` is gitignored.
- `data/` + `logs/` — runtime state (gitignored); `data/secrets/` holds the
  root token, unseal keys and per-service AppRole credentials.
- `.github/` — CI: `deploy.yml`, `validate.yml`, `rotate.yml`, `snapshot.yml`
  (**keep as-is**), PR template, CONTRIBUTING, dependabot.
- `.mcp.json` + `.claude/` — Claude Code + codegraph MCP wiring.
- `.claude/skills/` — shared AI skills (`vault-lifecycle`, `vault-secrets`,
  `add-service-approles`); registered for opencode via `opencode.jsonc`
  (`skills.paths`), so every agent uses the same files.
- `opencode.jsonc` + `.opencode/` — opencode project config, MCP and
  `/validate`, `/up`, `/down`, `/ps` commands.
- `docs/` — conceptual docs (architecture); operational content and
  troubleshooting live in `README.md`.
- `0.Project_info/` — user tooling (commit/merge/prompt flows); do not touch.

## Commands

- `make help` — all targets.
- `make dev` — all-in-one local bootstrap: `certs` + `up` + `init` + `unseal`
  then `approles` (idempotent).
- `make up` / `make down` — start / stop the 3-node cluster (up waits for
  health on `8201`–`8203`).
- `make validate` — health check per node + Raft peers
  (`sys/storage/raft/configuration`).
- `make approles` — base AppRole roles/policies (`admin`, `api-template`).
- `make add-service NAME=…` / `make write-secrets NAME=… SECRETS="…"` —
  register a service AppRole / write KV v2 secrets.
- `make snapshot logs shell clean` — snapshots, logs, shell, cleanup.
- CI mirrors the checks in this repo's own workflows (do not add new ones).

## Conventions

- The compose file is `vault-deploy/vault.compose.yml`; compose project name
  is `prod`; containers are `prod-vault-1/2/3`.
- All published ports bind to **loopback only** (`127.0.0.1:8201`–`8203`);
  nothing is exposed on the LAN. Nodes reach each other by container name
  (`prod-vault-N:8200`) on the `vault-network` bridge.
- Secrets model: KV v2 at `secret/`, data at `secret/data/<service>/<env>`
  (default `secret/<service>/dev`). Every sibling owns its path and writes it
  through its own `scripts/vault-secrets.sh` (idempotent);
  `aws/scripts/bootstrap-secrets.sh` bootstraps `postgres-app` + `redis`.
- Per-service AppRoles use **minimal read policies**: `--read-policy` with
  explicit `secret/data/<path>/*` entries (plus `sys/metrics` + `sys/health`).
  Prefer it over the broad `kv-reader` or `--create-policy`.
- `secret/api-template/dev` is **legacy** — migration only.
- Root token, unseal keys and AppRole credentials live in `data/secrets/`
  (gitignored, `chmod 600`); sibling `.secrets/` copies are gitignored too.
  Never commit them. `GPG_RECIPIENT` optionally encrypts unseal keys at init.
- Shell scripts: `set -euo pipefail` + a header comment only; no other
  comments.
- After Vault re-init (`make clean`), the root token changes: every sibling
  that mounts it (e.g. prometheus `vault-token`) must re-run its own
  `vault-secrets`/`make up` flow.
- Content in English; changes land through a PR. The existing workflows
  (deploy/rotate/snapshot/validate) stay untouched.

## CodeGraph

`.mcp.json`, `opencode.jsonc` and `.claude/settings.json` wire the codegraph
MCP server, but this repo has no `.codegraph/` index yet — indexing is the
user's decision (`codegraph init`). Until then, use the built-in
grep/read tools for code questions.
