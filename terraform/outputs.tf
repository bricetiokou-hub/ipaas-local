output "kafka_bootstrap_servers" {
  description = "Adresse bootstrap Kafka (interne cluster)"
  value       = var.enable_kafka ? "kafka-kafka-bootstrap.ipaas-transport:9092" : "N/A"
}

output "schema_registry_url" {
  description = "URL Schema Registry"
  value       = var.enable_schema_registry ? "http://schema-registry.ipaas-monitoring:8081" : "N/A"
}

output "kafka_ui_url" {
  description = "URL Kafka UI"
  value       = var.enable_kafka_ui ? "http://kafka-ui.${var.domain}" : "N/A"
}

output "nifi_url" {
  description = "URL Apache NiFi"
  value       = var.enable_nifi ? "http://nifi.${var.domain}/nifi" : "N/A"
}

output "minio_api_url" {
  description = "URL MinIO API"
  value       = var.enable_minio ? "http://minio.${var.domain}" : "N/A"
}

output "minio_console_url" {
  description = "URL MinIO Console"
  value       = var.enable_minio ? "http://minio-console.${var.domain}" : "N/A"
}

output "flink_dashboard_url" {
  description = "URL Flink Dashboard"
  value       = var.enable_flink ? "http://flink.${var.domain}" : "N/A"
}

output "apisix_gateway_url" {
  description = "URL APISIX Gateway"
  value       = var.enable_apisix ? "http://localhost:9080" : "N/A"
}

output "apisix_dashboard_url" {
  description = "URL APISIX Dashboard"
  value       = var.enable_apisix ? "http://apisix-dashboard.${var.domain}" : "N/A"
}

output "openbao_url" {
  description = "URL OpenBao"
  value       = var.enable_openbao ? "http://openbao.${var.domain}" : "N/A"
}

output "openmetadata_url" {
  description = "URL OpenMetadata"
  value       = var.enable_openmetadata ? "http://openmetadata.${var.domain}" : "N/A"
}

output "namespaces_created" {
  description = "Liste des namespaces créés"
  value       = var.namespaces
}
