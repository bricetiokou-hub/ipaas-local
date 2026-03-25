resource "helm_release" "openbao" {
  name             = "openbao"
  repository       = "https://openbao.github.io/openbao-helm/"
  chart            = "openbao"
  namespace        = var.namespace
  create_namespace = false
  wait             = true
  timeout          = 300

  set { name = "server.dev.enabled";        value = tostring(var.dev_mode) }
  set { name = "server.dev.devRootToken";   value = var.dev_token; type = "string" }
  set { name = "server.ha.enabled";         value = tostring(var.ha_enabled) }
  set { name = "server.ha.replicas";        value = var.ha_enabled ? "3" : "1" }
  set { name = "server.ingress.enabled";    value = "true" }
  set { name = "server.ingress.ingressClassName"; value = "nginx" }
  set { name = "server.ingress.hosts[0].host"; value = var.ingress_host }
  set { name = "server.resources.requests.memory"; value = "256Mi" }
  set { name = "server.resources.limits.memory";   value = "512Mi" }
}
