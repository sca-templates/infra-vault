#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

SECRETS_DIR="$PROJECT_DIR/data/secrets"
VAULT_ADDR="${VAULT_ADDR:-https://127.0.0.1:8201}"
export VAULT_SKIP_VERIFY=true

if [ -f "$SECRETS_DIR/root-token.txt" ]; then
  export VAULT_TOKEN
  VAULT_TOKEN=$(cat "$SECRETS_DIR/root-token.txt")
fi

if [ -z "${VAULT_TOKEN:-}" ]; then
  echo "ERROR: VAULT_TOKEN not set and root-token.txt not found."
  exit 1
fi

export VAULT_SKIP_VERIFY=true

# Use docker exec if vault CLI not on host
VAULT_CLI="vault"
if ! command -v vault &>/dev/null; then
  VAULT_CLI="docker exec -i -e VAULT_ADDR=https://prod-vault-1:8200 -e VAULT_TOKEN -e VAULT_SKIP_VERIFY prod-vault-1 vault"
fi

vault() {
  $VAULT_CLI "$@"
}

wait_for_leader() {
  echo "=== Waiting for active cluster leader ==="
  for i in $(seq 1 30); do
    local leader
    leader=$(vault read -field=leader_address sys/leader 2>/dev/null) || leader=""
    if [ -n "$leader" ]; then
      echo "  Cluster leader found: $leader"
      return 0
    fi
    echo "  Waiting for cluster leader (attempt $i/30)..."
    sleep 2
  done
  echo "ERROR: No cluster leader elected after 60s"
  return 1
}

wait_for_leader

echo "=== Enabling AppRole auth method ==="
if vault auth list -format=json 2>/dev/null | grep -q '"approle/"'; then
  echo "AppRole already enabled."
else
  vault auth enable approle 2>/dev/null || {
    echo "AppRole may already be enabled (ignoring)."
  }
fi

echo ""
echo "=== Creating policies ==="
vault policy write kv-reader - << 'POLICY'
path "secret/data/*" {
  capabilities = ["read", "list"]
}
path "secret/metadata/*" {
  capabilities = ["read", "list"]
}
POLICY

vault policy write kv-writer - << 'POLICY'
path "secret/data/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}
path "secret/metadata/*" {
  capabilities = ["read", "delete", "list"]
}
POLICY

vault policy write pki-client - << 'POLICY'
path "pki/issue/*" {
  capabilities = ["create", "read", "update"]
}
path "pki/cert/*" {
  capabilities = ["read"]
}
POLICY

vault policy write transit-encrypt - << 'POLICY'
path "transit/encrypt/*" {
  capabilities = ["create", "update"]
}
path "transit/decrypt/*" {
  capabilities = ["create", "update"]
}
POLICY

echo ""
echo "=== Creating AppRole roles ==="
create_approle() {
  local role_name="$1"
  local policies="$2"
  shift 2

  vault write "auth/approle/role/${role_name}" \
    token_policies="$policies" \
    token_ttl="1h" \
    token_max_ttl="24h" \
    bind_secret_id=true \
    secret_id_num_uses=0 \
    secret_id_ttl="0" \
    "$@"

  local role_id
  role_id=$(vault read -field=role_id "auth/approle/role/${role_name}/role-id")

  echo "  Role ID: $role_id"
  echo "$role_id" > "$SECRETS_DIR/approle-${role_name}-roleid.txt"

  local secret_id
  secret_id=$(vault write -f -field=secret_id "auth/approle/role/${role_name}/secret-id")

  echo "$secret_id" > "$SECRETS_DIR/approle-${role_name}-secretid.txt"
  chmod 0600 "$SECRETS_DIR/approle-${role_name}-roleid.txt" "$SECRETS_DIR/approle-${role_name}-secretid.txt"

  echo "  Secret ID: $secret_id"
}

create_approle "api-template" "kv-reader,pki-client"
create_approle "admin" "kv-writer,pki-client,transit-encrypt"

echo ""
echo "=== Verifying AppRole login ==="
TEST_ROLE="api-template"
TEST_ROLE_ID=$(cat "$SECRETS_DIR/approle-${TEST_ROLE}-roleid.txt")
TEST_SECRET_ID=$(cat "$SECRETS_DIR/approle-${TEST_ROLE}-secretid.txt")

TEST_TOKEN=$(vault write -field=token "auth/approle/login" \
  role_id="$TEST_ROLE_ID" \
  secret_id="$TEST_SECRET_ID" 2>/dev/null || echo "")

if [ -n "$TEST_TOKEN" ]; then
  echo "AppRole login successful for $TEST_ROLE."
  vault token lookup -tls-skip-verify "$TEST_TOKEN" | grep -E "policies|display_name" || true
else
  echo "WARNING: AppRole login verification failed."
fi

echo ""
echo "=== Summary ==="
echo "AppRole roles:"
vault list auth/approle/role 2>/dev/null || true
echo ""
echo "Credentials saved to: $SECRETS_DIR/"
ls -lh "$SECRETS_DIR"/approle-* 2>/dev/null || echo "  no approle files found"
