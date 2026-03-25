variable "namespace"       { type = string; default = "ipaas-monitoring" }
variable "kafka_bootstrap"  { type = string; default = "kafka-kafka-bootstrap.ipaas-transport:9092" }
variable "schema_registry"  { type = string; default = "http://schema-registry.ipaas-monitoring:8081" }
variable "ingress_host"     { type = string; default = "kafka-ui.local" }
