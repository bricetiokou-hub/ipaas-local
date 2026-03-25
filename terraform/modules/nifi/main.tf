resource "helm_release" "nifi" {
  name             = "nifi"
  repository       = "https://dysnix.github.io/charts/"
  chart            = "nifi"
  namespace        = var.namespace
  create_namespace = false
  wait             = true
  timeout          = 600

  set { name = "replicaCount";             value = var.replicas }
  set { name = "auth.enabled";             value = "false" }
  set { name = "properties.httpPort";      value = "8080" }
  set { name = "ingress.enabled";          value = "true" }
  set { name = "ingress.ingressClassName"; value = "nginx" }
  set { name = "ingress.hosts[0].host";   value = var.ingress_host }
  set { name = "ingress.hosts[0].paths[0].path";     value = "/" }
  set { name = "ingress.hosts[0].paths[0].pathType"; value = "Prefix" }
  set { name = "resources.requests.memory"; value = "1Gi" }
  set { name = "resources.limits.memory";   value = "2Gi" }
}
