# =============================================================================
# Environnement : LOCAL (k3d sur WSL2 / Windows)
# =============================================================================
environment           = "local"
kube_context          = "k3d-ipaas-local"
domain                = "local"
install_nginx_ingress = true
ingress_service_type  = "NodePort"

# Kafka — 1 replica KRaft, stockage éphémère
enable_kafka          = true
kafka_replicas        = 1
kafka_storage_type    = "ephemeral"

# Schema Registry
enable_schema_registry = true

# Kafka UI
enable_kafka_ui       = true

# NiFi — 1 replica, pas d'auth
enable_nifi           = true
nifi_replicas         = 1

# MinIO — standalone, 10Gi
enable_minio          = true
minio_mode            = "standalone"
minio_replicas        = 1
minio_storage_size    = "10Gi"
minio_root_user       = "minioadmin"
minio_root_password   = "MinIO@dmin123"

# Flink
enable_flink          = true

# APISIX — NodePort
enable_apisix         = true
apisix_gateway_type   = "NodePort"

# OpenBao — dev mode
enable_openbao        = true
openbao_dev_mode      = true
openbao_dev_token     = "root-token-local"
openbao_ha_enabled    = false

# OpenMetadata — basic auth
enable_openmetadata         = true
openmetadata_auth_provider  = "basic"
