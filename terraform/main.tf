# =============================================================================
# iPaaS Local — Terraform main.tf
# Infrastructure as Code pour le déploiement Kubernetes/Cloud
# =============================================================================

terraform {
  required_version = ">= 1.7.0"

  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.27"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.12"
    }
    kubectl = {
      source  = "gavinbunney/kubectl"
      version = "~> 1.14"
    }
  }

  # Backend S3 pour la production (désactivé en local)
  # backend "s3" {
  #   bucket = "my-terraform-state"
  #   key    = "ipaas/terraform.tfstate"
  #   region = "eu-west-1"
  # }
}

# ============================================================
# Providers
# ============================================================

provider "kubernetes" {
  config_path    = var.kubeconfig_path
  config_context = var.kube_context
}

provider "helm" {
  kubernetes {
    config_path    = var.kubeconfig_path
    config_context = var.kube_context
  }
}

provider "kubectl" {
  config_path    = var.kubeconfig_path
  config_context = var.kube_context
}

# ============================================================
# Namespaces iPaaS
# ============================================================

locals {
  namespaces = [
    "${var.namespace_prefix}-transport",
    "${var.namespace_prefix}-monitoring",
    "${var.namespace_prefix}-storage",
    "${var.namespace_prefix}-processing",
    "${var.namespace_prefix}-orchestration",
    "${var.namespace_prefix}-gateway",
    "${var.namespace_prefix}-security",
    "${var.namespace_prefix}-governance",
  ]
}

resource "kubernetes_namespace" "ipaas" {
  for_each = toset(local.namespaces)

  metadata {
    name = each.value
    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
      "ipaas.local/component"        = "namespace"
    }
  }
}

# ============================================================
# Strimzi Operator (Kafka)
# ============================================================

resource "helm_release" "strimzi_operator" {
  name       = "strimzi-operator"
  repository = "oci://quay.io/strimzi-helm-charts"
  chart      = "strimzi-kafka-operator"
  namespace  = "${var.namespace_prefix}-transport"
  version    = "0.51.0"

  set {
    name  = "watchNamespaces"
    value = "{${var.namespace_prefix}-transport}"
  }

  timeout    = 300
  wait       = true
  depends_on = [kubernetes_namespace.ipaas]
}

# ============================================================
# MinIO
# ============================================================

resource "helm_release" "minio" {
  name       = "minio"
  repository = "https://charts.bitnami.com/bitnami"
  chart      = "minio"
  namespace  = "${var.namespace_prefix}-storage"
  version    = "14.1.0"

  set {
    name  = "auth.rootUser"
    value = var.minio_root_user
  }

  set_sensitive {
    name  = "auth.rootPassword"
    value = var.minio_root_password
  }

  set {
    name  = "mode"
    value = var.minio_mode
  }

  set {
    name  = "persistence.size"
    value = var.minio_storage_size
  }

  set {
    name  = "persistence.storageClass"
    value = var.storage_class
  }

  timeout    = 600
  wait       = true
  depends_on = [kubernetes_namespace.ipaas]
}

# ============================================================
# OpenBao (Secrets Manager)
# ============================================================

resource "helm_release" "openbao" {
  name       = "openbao"
  repository = "https://openbao.github.io/openbao-helm"
  chart      = "openbao"
  namespace  = "${var.namespace_prefix}-security"

  set {
    name  = "server.dev.enabled"
    value = var.openbao_dev_mode
  }

  set_sensitive {
    name  = "server.dev.devRootToken"
    value = var.openbao_dev_token
  }

  set {
    name  = "ui.enabled"
    value = "true"
  }

  timeout    = 180
  wait       = true
  depends_on = [kubernetes_namespace.ipaas]
}

# ============================================================
# Outputs
# ============================================================

output "kafka_bootstrap_servers" {
  description = "Kafka bootstrap servers (internal)"
  value       = "ipaas-kafka-kafka-bootstrap.${var.namespace_prefix}-transport:9092"
}

output "minio_endpoint" {
  description = "MinIO S3 endpoint"
  value       = "http://minio.${var.namespace_prefix}-storage:9000"
}

output "openbao_address" {
  description = "OpenBao/Vault address"
  value       = "http://openbao.${var.namespace_prefix}-security:8200"
}
