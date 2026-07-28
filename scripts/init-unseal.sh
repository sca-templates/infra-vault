#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

VAULT_ADDR="${VAULT_ADDR:-https://127.0.0.1:8201}"
VAULT_SKIP_VERIFY="${VAULT_SKIP_VERIFY:-true}"
SECRETS_DIR="$PROJECT_DIR/data/secrets"
GPG_RECIPIENT="${GPG_RECIPIENT:-}"
UNSEAL_THRESHOLD=${UNSEAL_THRESHOLD:-3}
UNSEAL_TOTAL=${UNSEAL_TOTAL:-5}

# Node addresses — override with VAULT_NODE_ADDRS for custom setups
# Defaults to localhost mapped ports (Docker host access)
if [ -z "${VAULT_NODE_ADDRS:-}" ]; then
  NODE_ADDRS=(
    "https://127.0.0.1:8201"
    "https://127.0.0.1:8202"
    "https://127.0.0.1:8203"
  )
else
  IFS=' ' read -ra NODE_ADDRS <<< "$VAULT_NODE_ADDRS"
fi

export VAULT_SKIP_VERIFY=true
mkdir -p "$SECRETS_DIR"

api() {
  local method="$1" path="$2" data="${3:-}"
  local opts=(-sSk --request "$method")
  if [ -n "$data" ]; then
    opts+=(--data "$data")
  fi
  curl "${opts[@]}" "${VAULT_ADDR}${path}"
}

wait_for_node() {
  local addr="$1"
  echo "Waiting for $addr ..."
  for i in $(seq 1 30); do
    if curl -sSk "$addr/v1/sys/health" > /dev/null 2>&1; then
      echo "  ready."
      return 0
    fi
    sleep 2
  done
  echo "ERROR: $addr not ready after 60s"
  return 1
}

is_initialized() {
  curl -sSk "$VAULT_ADDR/v1/sys/health" 2>/dev/null | grep -q '"initialized":true'
}

is_sealed() {
  local addr="$1"
  curl -sSk "$addr/v1/sys/health" 2>/dev/null | grep -q '"sealed":true'
}

init_vault() {
  echo "=== Initializing Vault ==="
  local init_output
  init_output=$(curl -sSk --request PUT \
    --data "{\"secret_shares\":$UNSEAL_TOTAL,\"secret_threshold\":$UNSEAL_THRESHOLD}" \
    "$VAULT_ADDR/v1/sys/init")

  local root_token
  root_token=$(echo "$init_output" | python3 -c "
import sys, json
d = json.load(sys.stdin)
print(d.get('root_token', ''))
" 2>/dev/null) || root_token=""

  if [ -z "$root_token" ]; then
    echo "ERROR: Failed to initialize Vault. Response:"
    echo "$init_output"
    return 1
  fi

  local keys_file="$SECRETS_DIR/unseal-keys.txt"
  local token_file="$SECRETS_DIR/root-token.txt"

  echo "$init_output" | python3 -c "
import sys, json
d = json.load(sys.stdin)
print('\n'.join(d['keys_base64']))
" 2>/dev/null > "$keys_file"

  echo "$root_token" > "$token_file"
  echo "$init_output" > "$SECRETS_DIR/init-output.json"

  chmod 0600 "$keys_file" "$token_file"

  if [ -n "$GPG_RECIPIENT" ]; then
    echo "Encrypting with GPG for $GPG_RECIPIENT ..."
    gpg --encrypt --recipient "$GPG_RECIPIENT" \
      --output "${keys_file}.gpg" "$keys_file" 2>/dev/null
    gpg --encrypt --recipient "$GPG_RECIPIENT" \
      --output "${token_file}.gpg" "$token_file" 2>/dev/null
  fi

  echo "Keys saved to $SECRETS_DIR/"
}

unseal_node() {
  local addr="$1"
  local keys_file="$SECRETS_DIR/unseal-keys.txt"

  if [ ! -f "$keys_file" ]; then
    echo "ERROR: Unseal keys not found at $keys_file"
    return 1
  fi

  echo "Unsealing $addr ..."
  while IFS= read -r key; do
    [ -z "$key" ] && continue
    curl -sSk --request PUT \
      --data "{\"key\":\"$key\"}" \
      "$addr/v1/sys/unseal" > /dev/null
    sleep 0.5
  done < "$keys_file"
}

echo "=== Step 1: Initialize ==="
wait_for_node "${NODE_ADDRS[0]}"
if is_initialized; then
  echo "Vault already initialized."
else
  init_vault
fi

echo ""
echo "=== Step 2: Unseal nodes ==="
for addr in "${NODE_ADDRS[@]}"; do
  if is_sealed "$addr"; then
    unseal_node "$addr"
    if is_sealed "$addr"; then
      echo "  $addr still sealed — waiting and retrying..."
      sleep 5
      unseal_node "$addr"
    fi
    if is_sealed "$addr"; then
      echo "  WARNING: $addr still sealed after retry."
    else
      echo "  $addr unsealed."
    fi
  else
    echo "  $addr already unsealed."
  fi
  sleep 2
done

echo ""
echo "=== Cluster status ==="
export VAULT_TOKEN
VAULT_TOKEN=$(cat "$SECRETS_DIR/root-token.txt" 2>/dev/null || echo "")

curl -sSk "$VAULT_ADDR/v1/sys/health" | python3 -m json.tool 2>/dev/null || \
  curl -sSk "$VAULT_ADDR/v1/sys/health"

echo ""
echo "=== Done ==="
echo "Root token: $SECRETS_DIR/root-token.txt"
echo "Unseal keys: $SECRETS_DIR/unseal-keys.txt"
