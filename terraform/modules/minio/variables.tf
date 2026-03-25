variable "namespace"     { type = string; default = "ipaas-storage" }
variable "mode"          { type = string; default = "standalone" }
variable "replicas"      { type = number; default = 1 }
variable "root_user"     { type = string; default = "minioadmin" }
variable "root_password" { type = string; sensitive = true; default = "MinIO@dmin123" }
variable "storage_size"  { type = string; default = "10Gi" }
variable "ingress_host"  { type = string; default = "minio.local" }
variable "console_host"  { type = string; default = "minio-console.local" }
