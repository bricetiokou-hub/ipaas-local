output "url"       { value = "http://${var.ingress_host}" }
output "namespace" { value = var.namespace }
output "dev_token" { value = var.dev_token; sensitive = true }
