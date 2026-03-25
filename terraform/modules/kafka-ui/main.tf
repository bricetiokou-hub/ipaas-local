resource "helm_release" "kafka_ui" {
  name             = "kafka-ui"
  repository       = "https://provectus.github.io/kafka-ui-charts"
  chart            = "kafka-ui"
  namespace        = var.namespace
  create_namespace = false
  wait             = true
  timeout          = 120
  version          = "0.7.6"

  set { name = "replicaCount"; value = "1" }
  set { name = "yamlApplicationConfig.kafka.clusters[0].name";             value = "ipaas-local" }
  set { name = "yamlApplicationConfig.kafka.clusters[0].bootstrapServers"; value = var.kafka_bootstrap }
  set { name = "yamlApplicationConfig.kafka.clusters[0].schemaRegistry";   value = var.schema_registry }
  set { name = "ingress.enabled";                                           value = "true" }
  set { name = "ingress.ingressClassName";                                  value = "nginx" }
  set { name = "ingress.host";                                              value = var.ingress_host }
  set { name = "resources.requests.memory"; value = "256Mi" }
  set { name = "resources.limits.memory";   value = "512Mi" }
}
