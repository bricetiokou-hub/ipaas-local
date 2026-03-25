variable "namespace" {
  type    = string
  default = "ipaas-transport"
}
variable "kafka_version" {
  type    = string
  default = "3.7.0"
}
variable "kafka_replicas" {
  type    = number
  default = 1
}
variable "storage_type" {
  type    = string
  default = "ephemeral"
}
variable "storage_size" {
  type    = string
  default = "10Gi"
}
