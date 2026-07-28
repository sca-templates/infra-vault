# api-template — Vault-authenticated service

Servicio de ejemplo registrado en el cluster Vault local con AppRole y
secretos en KV v2.

## Prerequisitos

- Cluster Vault corriendo (`make dev` en la raíz del vault project)
- `jq` instalado (para parsear respuestas JSON)

## Obtener credenciales

```bash
make add-service NAME=api-template POLICIES=kv-reader,pki-client CREATE_POLICY=1
```

Las credenciales se guardan en:

- `data/secrets/approle-api-template-roleid.txt`
- `data/secrets/approle-api-template-secretid.txt`

## Variables de entorno

| Variable | Default | Descripción |
|---|---|---|
| `VAULT_ADDR` | `https://127.0.0.1:8201` | Dirección del cluster Vault |
| `VAULT_SKIP_VERIFY` | `true` | Saltar verificación TLS |
| `ROLE_ID` | *(requerido)* | AppRole Role ID |
| `SECRET_ID` | *(requerido)* | AppRole Secret ID |
| `VAULT_ENV` | `dev` | Namespace de entorno |
| `SERVICE_NAME` | `api-template` | Nombre del servicio en Vault |

## Uso

```bash
# 1. Copiar configuración
cp services/api-template/.env.example services/api-template/.env

# 2. Poner ROLE_ID y SECRET_ID (de data/secrets/)
echo "ROLE_ID=$(cat data/secrets/approle-api-template-roleid.txt)" >> services/api-template/.env
echo "SECRET_ID=$(cat data/secrets/approle-api-template-secretid.txt)" >> services/api-template/.env

# 3. Ejecutar — autentica, exporta secretos, abre shell
services/api-template/bin/start.sh

# O ejecutar un comando con los secretos cargados:
services/api-template/bin/start.sh node index.js
```

## Flujo

```
1. services/api-template/bin/start.sh
2.   ├─ Carga .env
3.   ├─ POST /v1/auth/approle/login → VAULT_TOKEN
4.   ├─ GET  /v1/secret/api-template/dev → exporta secretos como env vars
5.   ├─ Inicia loop de renovación de token (cada 60s)
6.   └─ exec "$@" (o shell interactivo)
```

## Secretos en Vault

Escritos en `secret/api-template/dev`:

```bash
make write-secrets NAME=api-template SECRETS="db_host=... db_port=5432 db_name=api_template db_user=... db_password=..."
```

Ver con:

```bash
vault kv get secret/api-template/dev
```
