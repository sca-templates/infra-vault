ui = true
disable_mlock = true
license_path = "/vault/config/vault-license.hclic"

# --- Configure the non-loopback interface ---
api_addr     = "https://prod-vault-3:8200"
cluster_addr = "https://prod-vault-3:8201"
cluster_name = "prod-vault"

# --- Plugin configuration ---
plugin_directory = "/vault/plugins/"
plugin_tmpdir    = "/vault/plugins/tmp"

# --- Listener configuration ---
listener "tcp" {
  address         = "[::]:8200"
  tls_disable        = "false"
  tls_cert_file      = "/vault/config/certs/vault.pem"
  tls_key_file       = "/vault/config/certs/vault.key"
  tls_client_ca_file = "/vault/config/certs/ca.pem"
}

# --- Integrated storage ---
storage "raft" {

  path    = "/vault/data"
  node_id = "prod-vault-3"

  # Rejoin/listener configuration for cluster node N+1
  retry_join {
    leader_api_addr          = "https://prod-vault-3:8200"
    leader_client_cert_file  = "/vault/config/certs/vault.pem"
    leader_client_key_file   = "/vault/config/certs/vault.key"
    leader_ca_cert_file      = "/vault/config/certs/ca.pem"
  }

  # Rejoin/listener configuration for cluster node N+2
  retry_join {
    leader_api_addr          = "https://prod-vault-3:8200"
    leader_client_cert_file  = "/vault/config/certs/vault.pem"
    leader_client_key_file   = "/vault/config/certs/vault.key"
    leader_ca_cert_file      = "/vault/config/certs/ca.pem"
  }
}
