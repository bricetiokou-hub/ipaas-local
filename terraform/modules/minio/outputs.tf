output "api_url"     { value = "http://${var.ingress_host}" }
output "console_url" { value = "http://${var.console_host}" }
output "namespace"   { value = var.namespace }
