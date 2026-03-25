variable "namespace"    { type = string; default = "ipaas-security" }
variable "dev_mode"     { type = bool; default = true }
variable "dev_token"    { type = string; sensitive = true; default = "root-token-local" }
variable "ha_enabled"   { type = bool; default = false }
variable "ingress_host" { type = string; default = "openbao.local" }
