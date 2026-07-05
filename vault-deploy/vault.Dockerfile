# syntax=docker/dockerfile:1
FROM hashicorp/vault-enterprise:1.21.0-ent

# Copy the config and license files
COPY local-config/hcl/vault-*.hcl     /vault/config/hcl/

# Copy the cert files
COPY local-config/certs/vault.pem /vault/config/certs/vault.pem
COPY local-config/certs/vault.key /vault/config/certs/vault.key
COPY local-config/certs/ca.pem    /vault/config/certs/ca.pem

RUN mkdir /vault/data/
RUN mkdir /vault/plugins/
RUN mkdir /vault/plugins/tmp

# Make sure Vault owns the Vault-related files
RUN chown -R vault:vault /vault

# Set ownership and mode for certificate files
RUN chown root:vault /vault/config/certs/vault.key
RUN chmod 0644       /vault/config/certs/vault.pem
RUN chmod 0644       /vault/config/certs/ca.pem
RUN chmod 0640       /vault/config/certs/vault.key

CMD vault server -config=${VAULT_CONFIG}/hcl/vault-${NODE_IDX}.hcl
