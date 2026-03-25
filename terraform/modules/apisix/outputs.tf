output "gateway_url"   { value = "http://localhost:9080" }
output "dashboard_url" { value = "http://${var.ingress_host}" }
output "namespace"     { value = var.namespace }
