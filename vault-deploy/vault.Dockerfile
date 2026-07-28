# syntax=docker/dockerfile:1
FROM hashicorp/vault:1.21

COPY hcl/vault-*.hcl     /vault/config/hcl/

COPY local-config/certs/vault.pem /vault/config/certs/vault.pem
COPY local-config/certs/vault.key /vault/config/certs/vault.key
COPY local-config/certs/ca.pem    /vault/config/certs/ca.pem

RUN mkdir -p \
    /vault/data \
    /vault/logs \
    /vault/plugins/tmp

RUN chown -R vault:vault /vault

RUN chown root:vault /vault/config/certs/vault.key
RUN chmod 0644       /vault/config/certs/vault.pem
RUN chmod 0644       /vault/config/certs/ca.pem
RUN chmod 0640       /vault/config/certs/vault.key

CMD vault server -config=${VAULT_CONFIG}/hcl/vault-${NODE_IDX}.hcl
