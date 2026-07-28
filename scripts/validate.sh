#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

if [ -z "${VAULT_NODE_ADDRS:-}" ]; then
  NODE_ADDRS=(
    "https://127.0.0.1:8201"
    "https://127.0.0.1:8202"
    "https://127.0.0.1:8203"
  )
else
  IFS=' ' read -ra NODE_ADDRS <<< "$VAULT_NODE_ADDRS"
fi

if [ -f "$PROJECT_DIR/data/secrets/root-token.txt" ]; then
  export VAULT_TOKEN
  VAULT_TOKEN=$(cat "$PROJECT_DIR/data/secrets/root-token.txt")
fi
export VAULT_SKIP_VERIFY=true

EXIT_CODE=0

for addr in "${NODE_ADDRS[@]}"; do
  echo "--- $addr ---"
  health=$(curl -sSk "$addr/v1/sys/health" 2>/dev/null || echo '{"error":"unreachable"}')

  initialized=$(echo "$health" | python3 -c "
import sys, json
try: print(str(json.load(sys.stdin).get('initialized','unknown')).lower())
except: print('parse-error')
" 2>/dev/null || echo "parse-error")

  sealed=$(echo "$health" | python3 -c "
import sys, json
try: print(str(json.load(sys.stdin).get('sealed','unknown')).lower())
except: print('parse-error')
" 2>/dev/null || echo "parse-error")

  cluster=$(echo "$health" | python3 -c "
import sys, json
try: print(json.load(sys.stdin).get('cluster_name','unknown'))
except: print('parse-error')
" 2>/dev/null || echo "parse-error")

  echo "  Initialized : $initialized"
  echo "  Sealed      : $sealed"
  echo "  Cluster     : $cluster"

  if [ "$initialized" != "true" ]; then
    echo "  ERROR: Not initialized"
    EXIT_CODE=1
  fi
  if [ "$sealed" != "false" ]; then
    echo "  ERROR: Sealed"
    EXIT_CODE=1
  fi
done

echo ""
echo "--- Raft Peers ---"
VAULT_ADDR="${NODE_ADDRS[0]}" \
  curl -sSk --header "X-Vault-Token: $VAULT_TOKEN" \
  "$VAULT_ADDR/v1/sys/storage/raft/configuration" 2>/dev/null \
  | python3 -c "
import sys, json
try:
  d = json.load(sys.stdin)
  for s in d.get('data',{}).get('config',{}).get('servers',[]):
    print(f\"  {s['node_id']:20s} leader={s.get('leader',False)} voter={s.get('voter',True)}\")
except: print('  (unable to query)')
" 2>/dev/null || echo "  (unable to query raft — is Vault unsealed?)"

echo ""
[ "$EXIT_CODE" -eq 0 ] && echo "All validations passed." || echo "Some validations FAILED."
exit "$EXIT_CODE"
