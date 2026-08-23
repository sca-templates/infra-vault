#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

SECRETS_DIR="$PROJECT_DIR/data/secrets"
export VAULT_SKIP_VERIFY=true

usage() {
  cat <<EOF
Usage: $0 <service-name> [key=value ... | --file <path>]

Populate secrets in KV for a service.

Environments:
  VAULT_ENV  Environment namespace (default: dev)
             Secrets written to secret/<service>/<VAULT_ENV>

Examples:
  $0 redis password=supersecret port=6379
  $0 postgresql --file secrets/postgresql.env
  $0 api --file .env.api
  VAULT_ENV=prod $0 api --file .env.prod
EOF
  exit 1
}

SERVICE_NAME="${1:-}"
shift 1 || true

if [ -z "$SERVICE_NAME" ]; then
  usage
fi

# Source .env for defaults (VAULT_ENV, VAULT_ADDR)
if [ -f "$PROJECT_DIR/.env" ]; then
  # shellcheck disable=SC1091
  source "$PROJECT_DIR/.env"
fi

VAULT_ADDR="${VAULT_ADDR:-https://127.0.0.1:8201}"
VAULT_ENV="${VAULT_ENV:-dev}"

if [ -f "$SECRETS_DIR/root-token.txt" ]; then
  export VAULT_TOKEN
  VAULT_TOKEN=$(cat "$SECRETS_DIR/root-token.txt")
fi

if [ -z "${VAULT_TOKEN:-}" ]; then
  echo "ERROR: VAULT_TOKEN not set and root-token.txt not found."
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

# Ensure KV v2 is enabled
if ! vault secrets list 2>/dev/null | grep -q '^secret/'; then
  echo "Enabling KV v2 at secret/ ..."
  vault secrets enable -path=secret kv-v2
fi

VAULT_PATH="secret/$SERVICE_NAME/$VAULT_ENV"

if [ "${1:-}" = "--file" ]; then
  FILE_PATH="${2:-}"
  if [ ! -f "$FILE_PATH" ]; then
    echo "ERROR: File not found: $FILE_PATH"
    exit 1
  fi
  echo "Reading secrets from: $FILE_PATH"

  ARGS=()
  while read -r line; do
    line="$(echo "$line" | xargs)"
    [ -z "$line" ] && continue
    [[ "$line" == \#* ]] && continue
    line="${line#export }"
    key="${line%%=*}"
    value="${line#*=}"
    if [ -n "$key" ]; then
      ARGS+=("$key=$value")
    fi
  done < "$FILE_PATH"

  if [ ${#ARGS[@]} -eq 0 ]; then
    echo "ERROR: No valid key=value pairs found in $FILE_PATH"
    exit 1
  fi

  echo "Writing to $VAULT_PATH"
  vault kv put "$VAULT_PATH" "${ARGS[@]}"
else
  if [ $# -eq 0 ]; then
    echo "ERROR: No key=value pairs provided."
    usage
  fi

  echo "Writing to $VAULT_PATH"
  vault kv put "$VAULT_PATH" "$@"
fi

echo ""
echo "=== Secrets written to $VAULT_PATH ==="
vault kv get "$VAULT_PATH"
