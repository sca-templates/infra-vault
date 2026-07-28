# Vault Cluster — 3-Nodo Raft + AppRole

Cluster autónomo de HashiCorp Vault con 3 nodos Raft, TLS auto-firmado,
autenticación AppRole para servicios, y single-command `make dev`.

## Quick Start

```bash
cp .env.example .env
# Opcional: cifrar unseal keys con GPG
#   GPG_RECIPIENT=tu@email.com make dev
make dev
make validate
```

## Architecture

```
┌──────────────────┐   ┌──────────────────┐   ┌──────────────────┐
│  prod-vault-1    │   │  prod-vault-2    │   │  prod-vault-3    │
│  :8200 → :8201   │   │  :8200 → :8202   │   │  :8200 → :8203   │
│  Raft leader     │──▶│  Raft voter      │──▶│  Raft voter      │
└────────┬─────────┘   └────────┬─────────┘   └────────┬─────────┘
         │                      │                      │
         └────────────────── mTLS ─────────────────────┘
                            │
                    ┌───────┴────────┐
                    │  AppRole Auth  │
                    │  ┌──────────┐  │
                    │  │ Services │  │
                    │  │ Redis    │  │
                    │  │ Kafka    │  │
                    │  │ API      │  │
                    │  │ Postgres │  │
                    │  └──────────┘  │
                    └────────────────┘
```

- **3 nodos Raft**: almacenamiento integrado, autodiscovery vía `retry_join`
- **TLS**: CA auto-firmada, mTLS entre nodos, HTTPS para clientes
- **AppRole**: autenticación service-to-service con `role_id` + `secret_id`
- **KV v2**: secretos organizados por `secret/<servicio>/<env>`
- **Shamir seal**: 5 keys, threshold 3 (dev); awskms (prod)

## Makefile Reference

| Target | Description | Requires |
|---|---|---|
| `make dev` | All-in-one: certs → up → init → unseal → approles | — |
| `make certs` | Generate CA + TLS server certificate | openssl |
| `make up` | Build Docker images + start 3 containers | Docker |
| `make down` | Stop cluster | — |
| `make init` | Initialize Vault (keys + root token) | Cluster up |
| `make unseal` | Apply unseal keys to all 3 nodes | Initialized |
| `make validate` | Health check per node + Raft peers | Unsealed |
| `make approles` | Enable AppRole + create base roles/policies | Unsealed, token |
| `make add-service` | Register a new service in Vault via AppRole | approles done |
| `make write-secrets` | Populate secrets for a service in KV | approles done |
| `make snapshot` | Take Raft snapshot to `data/snapshots/` | Unsealed |
| `make logs` | Tail logs from all 3 containers | Up |
| `make shell` | Open shell in prod-vault-1 | Up |
| `make clean` | Stop cluster + remove `data/` and `logs/` | — |

### Variables

| Variable | Default | Description |
|---|---|---|
| `GPG_RECIPIENT` | *(empty)* | GPG key ID/email to encrypt unseal keys |
| `UNSEAL_THRESHOLD` | `3` | Keys needed to unseal (of `UNSEAL_TOTAL`) |
| `UNSEAL_TOTAL` | `5` | Total unseal keys generated |
| `VAULT_ENV` | `dev` | Environment namespace for secrets |
| `FORCE` | `0` | Overwrite certs/roles without confirmation |
| `CREATE_POLICY` | `0` | Create service-specific policy in `add-service` |
| `VAULT_TOKEN_TTL` | `1h` | Token TTL for AppRole roles |
| `VAULT_TOKEN_MAX_TTL` | `24h` | Max token TTL for AppRole roles |

## Managing Services

### Register a new service

```bash
# Solo con policies existentes
make add-service NAME=redis POLICIES=kv-reader

# Con política propia (crea policy + acceso a secret/data/<name>/*)
make add-service NAME=redis POLICIES=kv-reader CREATE_POLICY=1

# Sobrescribir si ya existe
make add-service NAME=redis POLICIES=kv-reader FORCE=1
```

Esto crea:
- `data/secrets/approle-<name>-roleid.txt`
- `data/secrets/approle-<name>-secretid.txt`

### Store secrets for a service

```bash
# Clave=valor directo
make write-secrets NAME=redis SECRETS="password=abc123 port=6379"

# Desde archivo .env
make write-secrets NAME=postgresql SECRETS="--file /tmp/postgres.env"

# Entorno específico
VAULT_ENV=prod make write-secrets NAME=api SECRETS="key=val"
```

Se escriben en `secret/<name>/<VAULT_ENV>`.

### How a service authenticates at startup

El servicio necesita dos credenciales:

- **`ROLE_ID`** — público, puede ir en `.env` o config
- **`SECRET_ID`** — secreto, entregar vía Docker secret, SSM Parameter Store, o archivo montado

En el startup del servicio:

```bash
# 1. Login → recibe token temporal
VAULT_TOKEN=$(curl -sk \
  -X POST \
  -d "{\"role_id\":\"$ROLE_ID\",\"secret_id\":\"$SECRET_ID\"}" \
  "$VAULT_ADDR/v1/auth/approle/login" | jq -r '.auth.client_token')

# 2. Leer secretos
PASSWORD=$(curl -sk \
  -H "X-Vault-Token: $VAULT_TOKEN" \
  "$VAULT_ADDR/v1/secret/data/redis/$ENV" | jq -r '.data.data.password')
```

El token expira (default 1h). El servicio debe renovarlo antes del expiry.

### Base roles (created by `make dev`)

| Role | Policies | Use |
|---|---|---|
| `api-template` | `kv-reader`, `pki-client` | API — lee secretos + solicita certs TLS |
| `admin` | `kv-writer`, `pki-client`, `transit-encrypt` | Admin — escribe secretos, encripta, solicita certs |

### Base policies

| Policy | Capabilities |
|---|---|
| `kv-reader` | `read, list` en `secret/data/*` y `secret/metadata/*` |
| `kv-writer` | `create, read, update, delete, list` en `secret/data/*` |
| `pki-client` | `create, read, update` en `pki/issue/*`; `read` en `pki/cert/*` |
| `transit-encrypt` | `create, update` en `transit/encrypt/*` y `transit/decrypt/*` |

### Secret ID rotation

```bash
# Generar nuevo secret_id (el anterior sigue válido)
vault write -f auth/approle/role/<name>/secret-id

# O forzar rotación completa:
make add-service NAME=<name> POLICIES=<policies> FORCE=1
```

## Security

### Sealing

- Vault arranca **sealed**: todos los datos cifrados en reposo
- **Shamir seal** (dev): 5 unseal keys, threshold 3
- **awskms seal** (prod): usa AWS KMS, sin keys manuales
- Unseal keys + root token se guardan en `data/secrets/`
- Si `GPG_RECIPIENT` está definida, se cifran con GPG automáticamente

### AppRole

- `role_id` identifica el rol (público)
- `secret_id` es la contraseña (secreto)
- Token TTL: 1h default, max 24h
- Revocación inmediata: `vault delete auth/approle/role/<name>`

### TLS

- CA auto-firmada genera certificados para Vault
- mTLS entre nodos Raft
- `VAULT_SKIP_VERIFY=true` en desarrollo
- En producción, reemplazar con CA propia o ACM PCA

## File Structure

```
├── .env.example                 # Documentación de variables
├── Makefile                     # Orquestador
├── scripts/
│   ├── generate-certs.sh        # CA + TLS certs via openssl
│   ├── init-unseal.sh           # Init + unseal secuencial
│   ├── validate.sh              # Health check + Raft peers
│   ├── setup-approles.sh        # AppRole base setup
│   ├── add-service.sh           # Registrar nuevo servicio
│   ├── write-secrets.sh         # Poblar secretos en KV
│   └── snapshot.sh              # Raft snapshot
├── vault-deploy/
│   ├── vault.Dockerfile         # Vault 1.21 + config + certs
│   ├── vault.compose.yml        # 3-node compose con volúmenes
│   ├── vault.env                # Env vars del contenedor
│   ├── hcl/
│   │   ├── vault-1.hcl          # Config nodo 1 (Raft, TLS)
│   │   ├── vault-2.hcl
│   │   └── vault-3.hcl
│   └── local-config/certs/      # Certs generados (gitignored)
├── data/
│   ├── secrets/                 # Credenciales runtime (gitignored)
│   └── snapshots/               # Raft snapshots (gitignored)
├── config/vault.local.hcl/      # Overrides locales (root-owned)
└── .github/workflows/           # CI/CD: deploy, validate, rotate, snapshot
```

## Production (EC2)

Diferencias clave respecto a local dev:

1. **Seal**: `VAULT_SEAL_TYPE=awskms` + `KMS_KEY_ID`
2. **TLS**: reemplazar certs auto-firmados con CA propia o ACM PCA
3. **Addresses**: `api_addr` y `cluster_addr` apuntan a IPs privadas EC2 o ALB
4. **Sin Docker**: Vault binario corre directo en EC2
5. **HA**: mismo Raft, `retry_join` con IPs privadas EC2
6. **Secrets delivery**: AppRole `role_id`/`secret_id` vía SSM Parameter Store o Vault Agent

Los scripts funcionan en EC2 sin Docker — si `vault` CLI no está instalado,
hacen fallback a `docker exec` (solo en local).

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `curl: (35) SSL connect error` | Certs no generados | `make certs` |
| Vault init tarda ~10s | Raft formando cluster | Normal, esperar |
| `AppRole login failed` | Vault sealed | `make unseal` |
| `Role already exists` | Servicio ya registrado | `FORCE=1 make add-service` |
| `permission denied` en `.env` | Permisos incorrectos | `chmod 600 .env` |
| Script usa `docker exec` sin Docker | `vault` CLI no instalado | `apt install vault` o ignorar |
