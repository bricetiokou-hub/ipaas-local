resource "helm_release" "openmetadata" {
  name             = "openmetadata"
  repository       = "https://helm.open-metadata.org/"
  chart            = "openmetadata"
  namespace        = var.namespace
  create_namespace = false
  wait             = true
  timeout          = 600

  set { name = "global.authentication.provider"; value = var.auth_provider }
  set { name = "ingress.enabled";                value = "true" }
  set { name = "ingress.className";              value = "nginx" }
  set { name = "ingress.hosts[0].host";          value = var.ingress_host }
  set { name = "ingress.hosts[0].paths[0].path"; value = "/" }
  set { name = "ingress.hosts[0].paths[0].pathType"; value = "Prefix" }
  set { name = "resources.requests.memory";      value = "1Gi" }
  set { name = "resources.limits.memory";        value = "2Gi" }
}
