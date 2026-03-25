variable "namespace"       { type = string; default = "ipaas-monitoring" }
variable "kafka_bootstrap"  { type = string; default = "kafka-kafka-bootstrap.ipaas-transport:9092" }
variable "image"            { type = string; default = "confluentinc/cp-schema-registry:7.6.0" }
