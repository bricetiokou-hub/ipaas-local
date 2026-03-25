output "bootstrap_servers" {
  value = "kafka-kafka-bootstrap.${var.namespace}:9092"
}
output "namespace" {
  value = var.namespace
}
