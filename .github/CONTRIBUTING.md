# Contributing to sca-vault

> Vault secrets for the local stack — 3-node HashiCorp Vault Raft cluster with
> AppRole authentication for services and KV v2 secrets consumed by
> postgres-app, redis, kafka, consul, grafana and prometheus. Docs-as-code: all
> changes land through a PR with review.

## Ground rules

- **English only** — notes, commits, and PR descriptions are written in English.
- **No secrets in the repo** — `data/` (root token, unseal keys, AppRole
  credentials), `logs/` and sibling `.secrets/` are gitignored; never commit
  tokens, role IDs or passwords.
- **Docs-as-code** — every change goes through a pull request and is reviewed.
- **Leave the workflows alone** — `.github/workflows/{deploy,validate,rotate,snapshot}.yml`
  are the repo's own CI/CD; do not modify them unless explicitly asked.

## Repository layout

```text
Makefile                 help | certs | up | down | init | unseal | dev | validate | approles | add-service | write-secrets | snapshot | logs | shell | clean
scripts/                 generate-certs.sh | init-unseal.sh | validate.sh | setup-approles.sh | add-service.sh | write-secrets.sh | snapshot.sh
vault-deploy/            vault.compose.yml | vault.Dockerfile | vault.env | hcl/vault-{1,2,3}.hcl | local-config/certs/
shared-deploy/           cluster-env.yml (shared vault-network)
.env.example             Non-secret defaults, ports and VAULT_ENV
.github/                 Workflows (deploy/validate/rotate/snapshot), PR template, dependabot, link-check config
```

## Adding or changing a service secret

1. Register the service AppRole with a **minimal** policy: use
   `scripts/add-service.sh <name> "" --read-policy "secret/data/<path>/*"`
   (explicit read+list paths + `sys/metrics` + `sys/health`) — prefer it over
   the broad `kv-reader` or `--create-policy`.
2. Model the flow in the sibling repo's own `scripts/vault-secrets.sh`
   (idempotent, `FORCE=1` to overwrite) instead of ad-hoc
   `add-service.sh`/`write-secrets.sh` calls.
3. Keep the secrets model documented: `secret/<service>/<env>` paths in the
   README and `docs/architecture.md`.
4. Never hard-code secrets in compose files, scripts or docs; they live in KV
   and are read at runtime.

## Contribution flow

1. Branch off `main`: `git checkout -b feat/<topic>`.
2. Create or edit the files following the conventions above.
3. Run the checks (see Tooling).
4. Open a PR and fill the checklist from the template.

## Definition of done

- [ ] Content is in English.
- [ ] `.env.example` is updated when new variables are added.
- [ ] No secrets or tokens are committed.
- [ ] `make validate` passes locally (cluster up + unsealed).
- [ ] `docker compose -f vault-deploy/vault.compose.yml config --quiet` passes.
- [ ] `shellcheck scripts/*.sh` passes.
- [ ] `markdownlint` and link check pass (CI runs them too).
- [ ] `README.md` / `docs/` are updated when the cluster, ports, secret paths
      or commands change.
- [ ] Existing workflows under `.github/workflows/` are untouched.

## Tooling

```sh
# Live validation (health per node + Raft peers) — needs the cluster up
make validate

# Static config checks (same as CI)
shellcheck scripts/*.sh
docker compose -f vault-deploy/vault.compose.yml config --quiet

# Lint markdown
npx --yes markdownlint-cli2 README.md AGENTS.md CLAUDE.md .github/PULL_REQUEST_TEMPLATE.md .github/CONTRIBUTING.md docs/**/*.md .claude/skills/**/SKILL.md .opencode/command/*.md

# Check links in a single file (config lives in .github/)
npx --yes markdown-link-check -c .github/markdown-link-check.json <file>
```

## License

This repository is licensed under the MIT License (see [LICENSE](../LICENSE)).
