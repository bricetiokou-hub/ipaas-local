# =============================================================================
# iPaaS Local — Terraform variables.tf
# =============================================================================

variable "kubeconfig_path" {
  description = "Chemin vers le fichier kubeconfig"
  type        = string
  default     = "~/.kube/config"
}

variable "kube_context" {
  description = "Contexte Kubernetes à utiliser"
  type        = string
  default     = "k3d-ipaas-local"
}

variable "namespace_prefix" {
  description = "Préfixe pour les namespaces Kubernetes"
  type        = string
  default     = "ipaas"
}

variable "storage_class" {
  description = "StorageClass Kubernetes pour les PVCs"
  type        = string
  default     = "local-path"
}

variable "domain" {
  description = "Domaine de base pour les Ingress"
  type        = string
  default     = "ipaas.local"
}

variable "ingress_class" {
  description = "Classe Ingress à utiliser"
  type        = string
  default     = "nginx"
}

# ============================================================
# Kafka
# ============================================================

variable "kafka_version" {
  description = "Version d'Apache Kafka"
  type        = string
  default     = "4.1.0"
}

variable "kafka_replicas" {
  description = "Nombre de brokers Kafka"
  type        = number
  default     = 3
}

# ============================================================
# MinIO
# ============================================================

variable "minio_root_user" {
  description = "Utilisateur root MinIO"
  type        = string
  default     = "minioadmin"
}

variable "minio_root_password" {
  description = "Mot de passe root MinIO"
  type        = string
  sensitive   = true
  default     = "MinIO@dmin123"
}

variable "minio_mode" {
  description = "Mode de déploiement MinIO (standalone ou distributed)"
  type        = string
  default     = "standalone"

  validation {
    condition     = contains(["standalone", "distributed"], var.minio_mode)
    error_message = "minio_mode doit être 'standalone' ou 'distributed'."
  }
}

variable "minio_storage_size" {
  description = "Taille du stockage MinIO par nœud"
  type        = string
  default     = "10Gi"
}

# ============================================================
# OpenBao
# ============================================================

variable "openbao_dev_mode" {
  description = "Activer le mode développement OpenBao (NE PAS utiliser en production)"
  type        = bool
  default     = true
}

variable "openbao_dev_token" {
  description = "Token root de développement OpenBao"
  type        = string
  sensitive   = true
  default     = "root-token-local"
}

# ============================================================
# Features toggles
# ============================================================

variable "install_openmetadata" {
  description = "Installer OpenMetadata (lourd, ~8GB RAM requis)"
  type        = bool
  default     = false
}

variable "install_nifi" {
  description = "Installer Apache NiFi"
  type        = bool
  default     = true
}

variable "install_flink" {
  description = "Installer Apache Flink"
  type        = bool
  default     = true
}
