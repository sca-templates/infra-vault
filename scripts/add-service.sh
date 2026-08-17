#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

SECRETS_DIR="$PROJECT_DIR/data/secrets"
VAULT_ADDR="${VAULT_ADDR:-https://127.0.0.1:8201}"
export VAULT_SKIP_VERIFY=true

usage() {
  cat <<EOF
Usage: $0 <service-name> <policies> [options]

Register a new service in Vault via AppRole.

Arguments:
  service-name   Name of the service (becomes the AppRole role name)
  policies       Comma-separated list of policies to attach

Options:
  --create-policy  Create a policy named after the service with access to
                   secret/data/<service>/*
  --read-policy    Comma-separated secret paths (e.g.
                   "secret/data/redis/*,secret/data/postgres-app/*") that the
                   service must be able to READ; creates a <service>-read
                   policy granting read+list on those paths and attaches it.
  --force          Overwrite existing role without confirmation

Examples:
  $0 redis    kv-reader
  $0 myapp    kv-writer,pki-client
  $0 myapp    kv-writer --create-policy
  $0 myapp    myapp,kv-writer --create-policy --force
EOF
  exit 1
}

SERVICE_NAME="${1:-}"
POLICIES="${2:-}"
CREATE_POLICY=false
READ_POLICY=""
FORCE=false

# Consume remaining args after service-name + policies.
shift 2 2>/dev/null || true
while [ "$#" -gt 0 ]; do
  case "$1" in
    --create-policy) CREATE_POLICY=true ;;
    --read-policy)
      shift
      [ "$#" -ge 1 ] || { echo "ERROR: --read-policy requires a value"; usage; }
      READ_POLICY="$1"
      ;;
    --force) FORCE=true ;;
    *) echo "ERROR: Unknown option: $1"; usage ;;
  esac
  shift
done

if [ -z "$SERVICE_NAME" ]; then
  usage
fi
if [ -z "$POLICIES" ] && [ -z "$READ_POLICY" ] && [ "$CREATE_POLICY" != true ]; then
  usage
fi

# Validate service name (alphanumeric + hyphens only)
if ! echo "$SERVICE_NAME" | grep -qE '^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?$'; then
  echo "ERROR: Invalid service name '$SERVICE_NAME'. Use alphanumeric and hyphens only."
  exit 1
fi

if [ -f "$SECRETS_DIR/root-token.txt" ]; then
  export VAULT_TOKEN
  VAULT_TOKEN=$(cat "$SECRETS_DIR/root-token.txt")
fi

if [ -z "${VAULT_TOKEN:-}" ]; then
  echo "ERROR: VAULT_TOKEN not set and root-token.txt not found."
  echo "Run 'make approles' first, or set VAULT_TOKEN."
  exit 1
fi

# Docker exec fallback
VAULT_CLI="vault"
if ! command -v vault &>/dev/null; then
  VAULT_CLI="docker exec -i -e VAULT_ADDR=https://prod-vault-1:8200 -e VAULT_TOKEN -e VAULT_SKIP_VERIFY prod-vault-1 vault"
fi

vault() {
  $VAULT_CLI "$@"
}

echo "=== Adding service: $SERVICE_NAME ==="
echo ""

# Create service-specific policy if requested
if [ "$CREATE_POLICY" == true ]; then
  POLICY_NAME="$SERVICE_NAME"
  if vault policy list 2>/dev/null | grep -q "^${POLICY_NAME}$"; then
    echo "Policy '$POLICY_NAME' already exists, skipping creation."
  else
    echo "Creating policy '$POLICY_NAME' (secret/data/${SERVICE_NAME}/*)..."
    vault policy write "$POLICY_NAME" - << POLICY
path "secret/data/${SERVICE_NAME}/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}
path "secret/metadata/${SERVICE_NAME}/*" {
  capabilities = ["read", "delete", "list"]
}
POLICY
  fi

  # Auto-include the service policy if not already in the list
  if ! echo ",$POLICIES," | grep -q ",${POLICY_NAME},"; then
    POLICIES="${POLICY_NAME},${POLICIES}"
  fi
fi

# Create a read-only policy covering the given secret paths, if requested
if [ -n "$READ_POLICY" ]; then
  POLICY_NAME="${SERVICE_NAME}-read"
  {
    echo "path \"sys/metrics\" { capabilities = [\"read\"] }"
    echo "path \"sys/health\" { capabilities = [\"read\"] }"
    echo ""
    IFS=',' read -ra PATHS <<< "$READ_POLICY"
    for p in "${PATHS[@]}"; do
      echo "path \"${p}\" { capabilities = [\"read\", \"list\"] }"
    done
  } > "$SECRETS_DIR/policy-${SERVICE_NAME}-read.hcl"
  vault policy write "$POLICY_NAME" - < "$SECRETS_DIR/policy-${SERVICE_NAME}-read.hcl"
  rm -f "$SECRETS_DIR/policy-${SERVICE_NAME}-read.hcl"

  if ! echo ",$POLICIES," | grep -q ",${POLICY_NAME},"; then
    POLICIES="${POLICY_NAME},${POLICIES}"
  fi
fi

# Check if role already exists
if vault read "auth/approle/role/${SERVICE_NAME}" > /dev/null 2>&1; then
  if [ "$FORCE" != true ]; then
    echo "ERROR: Role '${SERVICE_NAME}' already exists. Use --force to overwrite."
    exit 1
  fi
  echo "Role '${SERVICE_NAME}' exists, deleting (--force)..."
  vault delete "auth/approle/role/${SERVICE_NAME}"
fi

TOKEN_TTL="${VAULT_TOKEN_TTL:-1h}"
TOKEN_MAX_TTL="${VAULT_TOKEN_MAX_TTL:-24h}"

# Normalize the policy list: strip empty entries + trailing commas so Vault
# never receives a token_policies value like "redis-read,".
POLICIES="$(echo "$POLICIES" | tr ',' '\n' | sed '/^[[:space:]]*$/d' | paste -sd, -)"

echo "Creating AppRole role: $SERVICE_NAME"
vault write "auth/approle/role/${SERVICE_NAME}" \
  token_policies="$POLICIES" \
  token_ttl="$TOKEN_TTL" \
  token_max_ttl="$TOKEN_MAX_TTL" \
  bind_secret_id=true \
  secret_id_num_uses=0 \
  secret_id_ttl="0"

ROLE_ID=$(vault read -field=role_id "auth/approle/role/${SERVICE_NAME}/role-id")
echo "$ROLE_ID" > "$SECRETS_DIR/approle-${SERVICE_NAME}-roleid.txt"

SECRET_ID=$(vault write -f -field=secret_id "auth/approle/role/${SERVICE_NAME}/secret-id")
echo "$SECRET_ID" > "$SECRETS_DIR/approle-${SERVICE_NAME}-secretid.txt"

chmod 0600 "$SECRETS_DIR/approle-${SERVICE_NAME}-roleid.txt" "$SECRETS_DIR/approle-${SERVICE_NAME}-secretid.txt"

echo ""
echo "=== Service $SERVICE_NAME added ==="
echo "  Role ID: $ROLE_ID"
echo "  Secret ID: $SECRET_ID"
echo "  Policies: $POLICIES"
echo ""
echo "Credentials saved to:"
ls -lh "$SECRETS_DIR/approle-${SERVICE_NAME}"*
