resource "kubernetes_deployment" "schema_registry" {
  metadata {
    name      = "schema-registry"
    namespace = var.namespace
    labels    = { app = "schema-registry" }
  }
  spec {
    replicas = 1
    selector { match_labels = { app = "schema-registry" } }
    template {
      metadata { labels = { app = "schema-registry" } }
      spec {
        container {
          name  = "schema-registry"
          image = var.image
          port { container_port = 8081 }
          env {
            name  = "SCHEMA_REGISTRY_HOST_NAME"
            value_from {
              field_ref { field_path = "status.podIP" }
            }
          }
          env { name = "SCHEMA_REGISTRY_KAFKASTORE_BOOTSTRAP_SERVERS"; value = var.kafka_bootstrap }
          env { name = "SCHEMA_REGISTRY_LISTENERS";                    value = "http://0.0.0.0:8081" }
          env { name = "SCHEMA_REGISTRY_KAFKASTORE_TOPIC_REPLICATION_FACTOR"; value = "1" }
          resources {
            requests = { memory = "256Mi"; cpu = "100m" }
            limits   = { memory = "512Mi"; cpu = "500m" }
          }
        }
      }
    }
  }
}

resource "kubernetes_service" "schema_registry" {
  metadata { name = "schema-registry"; namespace = var.namespace }
  spec {
    selector = { app = "schema-registry" }
    port { port = 8081; target_port = 8081 }
    type = "ClusterIP"
  }
}
