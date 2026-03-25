variable "namespace"    { type = string; default = "ipaas-gateway" }
variable "gateway_type" { type = string; default = "NodePort" }
variable "ingress_host" { type = string; default = "apisix-dashboard.local" }
