# =============================================================================
# Environnement : OPENSHIFT
# =============================================================================
environment           = "openshift"
kube_context          = "default/api-cluster-example-com:6443/admin"   # adapter
domain                = "apps.cluster.example.com"
install_nginx_ingress = false  # OpenShift a son propre Ingress/Router

# Kafka — 3 replicas KRaft, stockage persistant
enable_kafka          = true
kafka_replicas        = 3
kafka_storage_type    = "persistent-claim"
kafka_storage_size    = "50Gi"

enable_schema_registry = true

enable_kafka_ui       = true

# NiFi — 3 replicas avec auth
enable_nifi           = true
nifi_replicas         = 3

# MinIO — distributed 4 nœuds
enable_minio          = true
minio_mode            = "distributed"
minio_replicas        = 4
minio_storage_size    = "100Gi"
minio_root_user       = "minioadmin"
# minio_root_password = défini dans un secret Kubernetes, ne pas mettre ici en clair

# Flink
enable_flink          = true

# APISIX — ClusterIP avec Route OpenShift
enable_apisix         = true
apisix_gateway_type   = "ClusterIP"

# OpenBao — HA Raft
enable_openbao        = true
openbao_dev_mode      = false
openbao_ha_enabled    = true

# OpenMetadata — SSO selon configuration cluster
enable_openmetadata         = true
openmetadata_auth_provider  = "basic"   # remplacer par "google" ou "saml" selon l'environnement
