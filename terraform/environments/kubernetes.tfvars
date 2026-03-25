# =============================================================================
# Environnement : KUBERNETES PRODUCTION
# =============================================================================
environment           = "kubernetes"
kube_context          = "prod-k8s-cluster"   # adapter selon votre contexte
domain                = "ipaas.example.com"
install_nginx_ingress = true
ingress_service_type  = "LoadBalancer"

# Kafka — 3 replicas KRaft HA
enable_kafka          = true
kafka_replicas        = 3
kafka_storage_type    = "persistent-claim"
kafka_storage_size    = "100Gi"

enable_schema_registry = true

enable_kafka_ui       = true

# NiFi — 3 replicas
enable_nifi           = true
nifi_replicas         = 3

# MinIO — distributed HA
enable_minio          = true
minio_mode            = "distributed"
minio_replicas        = 4
minio_storage_size    = "500Gi"
minio_root_user       = "minioadmin"
# minio_root_password  = à passer via TF_VAR_minio_root_password ou Vault

# Flink
enable_flink          = true

# APISIX — LoadBalancer avec TLS
enable_apisix         = true
apisix_gateway_type   = "LoadBalancer"

# OpenBao — HA Raft 3 nœuds
enable_openbao        = true
openbao_dev_mode      = false
openbao_ha_enabled    = true

# OpenMetadata — SSO
enable_openmetadata         = true
openmetadata_auth_provider  = "google"   # adapter selon le SSO de l'entreprise
