resource "helm_release" "apisix" {
  name             = "apisix"
  repository       = "https://charts.apiseven.com"
  chart            = "apisix"
  namespace        = var.namespace
  create_namespace = false
  wait             = true
  timeout          = 300
  version          = "2.8.0"

  set { name = "apisix.enabled";              value = "true" }
  set { name = "gateway.type";                value = var.gateway_type }
  set { name = "gateway.http.nodePort";       value = "9080" }
  set { name = "dashboard.enabled";           value = "true" }
  set { name = "dashboard.ingress.enabled";   value = "true" }
  set { name = "dashboard.ingress.className"; value = "nginx" }
  set { name = "dashboard.ingress.hosts[0].host"; value = var.ingress_host }
  set { name = "etcd.replicaCount";           value = "1" }
  set { name = "etcd.persistence.enabled";    value = "true" }
  set { name = "etcd.persistence.size";       value = "2Gi" }
}
