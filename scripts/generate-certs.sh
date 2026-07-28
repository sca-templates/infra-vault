#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CERTS_DIR="$PROJECT_DIR/vault-deploy/local-config/certs"
CNF_FILE="$CERTS_DIR/vault-cert.cnf"
DAYS=${1:-3650}

mkdir -p "$CERTS_DIR"

FORCE=${FORCE:-0}
if [ -f "$CERTS_DIR/vault.pem" ] && [ -f "$CERTS_DIR/vault.key" ]; then
  if [ "$FORCE" = "1" ]; then
    echo "Overwriting existing certificates (FORCE=1)."
  elif [ -t 0 ]; then
    read -rp "Certificates already exist. Overwrite? [y/N] " confirm
    if [[ ! "$confirm" =~ ^[Yy] ]]; then
      echo "Aborting."
      exit 0
    fi
  else
    echo "Certificates already exist — use FORCE=1 to regenerate, or remove them manually."
    echo "  rm -f $CERTS_DIR/vault.pem $CERTS_DIR/vault.key"
    exit 0
  fi
fi

echo "=== Generating CA ==="
openssl genrsa -out "$CERTS_DIR/ca.key" 4096
openssl req -x509 -new -nodes \
  -key "$CERTS_DIR/ca.key" \
  -sha256 -days "$DAYS" \
  -subj "/CN=vault-ca" \
  -out "$CERTS_DIR/ca.pem"

echo "=== Generating Vault certificate ==="
openssl genrsa -out "$CERTS_DIR/vault.key" 4096

openssl req -new \
  -key "$CERTS_DIR/vault.key" \
  -out "$CERTS_DIR/vault.csr" \
  -config "$CNF_FILE"

openssl x509 -req \
  -in "$CERTS_DIR/vault.csr" \
  -CA "$CERTS_DIR/ca.pem" \
  -CAkey "$CERTS_DIR/ca.key" \
  -CAcreateserial \
  -out "$CERTS_DIR/vault.pem" \
  -days "$DAYS" \
  -sha256 \
  -extfile "$CNF_FILE" \
  -extensions req_ext

echo "=== Setting permissions ==="
chmod 0644 "$CERTS_DIR/ca.pem" "$CERTS_DIR/vault.pem"
chmod 0640 "$CERTS_DIR/ca.key" "$CERTS_DIR/vault.key"

echo "=== Verification ==="
openssl verify -CAfile "$CERTS_DIR/ca.pem" "$CERTS_DIR/vault.pem"

echo "Done — Certificates generated in: $CERTS_DIR"
ls -lh "$CERTS_DIR"/*.pem "$CERTS_DIR"/*.key 2>/dev/null
