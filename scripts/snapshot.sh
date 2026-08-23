#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

SNAPSHOT_DIR="$PROJECT_DIR/data/snapshots"
TIMESTAMP=$(date +%Y%m%d-%H%M%S)
SNAPSHOT_FILE="$SNAPSHOT_DIR/raft-snapshot-${TIMESTAMP}.snap"
CONTAINER=${VAULT_CONTAINER:-prod-vault-1}
VAULT_ADDR=${VAULT_ADDR:-https://prod-vault-1:8200}
export VAULT_SKIP_VERIFY=true

if [ -f "$PROJECT_DIR/data/secrets/root-token.txt" ]; then
  VAULT_TOKEN=$(cat "$PROJECT_DIR/data/secrets/root-token.txt")
fi

mkdir -p "$SNAPSHOT_DIR"

echo "Taking Raft snapshot from $CONTAINER ..."
if command -v docker &>/dev/null && docker ps --format '{{.Names}}' 2>/dev/null | grep -q "^${CONTAINER}$"; then
  docker exec "$CONTAINER" \
    vault operator raft snapshot save \
    -tls-skip-verify \
    "/vault/data/raft-snapshot-${TIMESTAMP}.snap" > /dev/null

  docker cp "$CONTAINER:/vault/data/raft-snapshot-${TIMESTAMP}.snap" "$SNAPSHOT_FILE" > /dev/null
  docker exec "$CONTAINER" rm -f "/vault/data/raft-snapshot-${TIMESTAMP}.snap"
else
  VAULT_ADDR="$VAULT_ADDR" VAULT_SKIP_VERIFY=true VAULT_TOKEN="$VAULT_TOKEN" \
    vault operator raft snapshot save "$SNAPSHOT_FILE"
fi

SIZE=$(stat -c%s "$SNAPSHOT_FILE" 2>/dev/null || stat -f%z "$SNAPSHOT_FILE" 2>/dev/null || echo "?")
echo "Snapshot saved: $SNAPSHOT_FILE (${SIZE} bytes)"

find "$SNAPSHOT_DIR" -name '*.snap' -mtime +30 -delete 2>/dev/null && echo "Cleaned snapshots older than 30 days."
