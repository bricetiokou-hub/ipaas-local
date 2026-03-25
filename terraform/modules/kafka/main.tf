resource "helm_release" "strimzi_operator" {
  name             = "strimzi-kafka-operator"
  repository       = "https://strimzi.io/charts/"
  chart            = "strimzi-kafka-operator"
  namespace        = var.namespace
  create_namespace = false
  version          = "0.40.0"
  wait             = true
  timeout          = 300

  set {
    name  = "watchNamespaces"
    value = "{${var.namespace}}"
  }
  set {
    name  = "resources.requests.memory"
    value = "256Mi"
  }
  set {
    name  = "resources.limits.memory"
    value = "512Mi"
  }
}

# Kafka KRaft Cluster CR
resource "kubectl_manifest" "kafka_node_pool" {
  yaml_body  = templatefile("${path.module}/templates/kafka-node-pool.yaml.tpl", {
    namespace    = var.namespace
    replicas     = var.kafka_replicas
    storage_type = var.storage_type
    storage_size = var.storage_size
  })
  depends_on = [helm_release.strimzi_operator]
}

resource "kubectl_manifest" "kafka_cluster" {
  yaml_body  = templatefile("${path.module}/templates/kafka-cluster.yaml.tpl", {
    namespace   = var.namespace
    kafka_version = var.kafka_version
  })
  depends_on = [kubectl_manifest.kafka_node_pool]
}

resource "kubectl_manifest" "kafka_topics" {
  for_each = {
    "test-echange-001" = "test.echange.001"
    "audit-events"     = "audit.events"
    "dead-letter"      = "dead.letter"
  }
  yaml_body = templatefile("${path.module}/templates/kafka-topic.yaml.tpl", {
    namespace  = var.namespace
    cr_name    = each.key
    topic_name = each.value
    replicas   = min(var.kafka_replicas, 3)
  })
  depends_on = [kubectl_manifest.kafka_cluster]
}
