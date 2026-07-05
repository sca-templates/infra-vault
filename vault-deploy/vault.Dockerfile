# syntax=docker/dockerfile:1
FROM hashicorp/vault-enterprise:<version_tag>

# Copy the config and license files
COPY local-config/hcl/vault-*.hcl     /vault/config/hcl/
COPY local-config/vault-license.hclic /vault/config/vault-license.hclic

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
RUN chown root:vault /vault/config/certs/vault-key.pem
RUN chmod 0644       /vault/config/certs/vault-cert.pem
RUN chmod 0644       /vault/config/certs/vault-ca.pem
RUN chmod 0640       /vault/config/certs/vault-key.pem

CMD vault server -config=${VAULT_CONFIG}/hcl/vault-${NODE_IDX}.hcl
