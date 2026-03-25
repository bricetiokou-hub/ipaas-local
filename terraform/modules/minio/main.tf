resource "helm_release" "minio" {
  name             = "minio"
  repository       = "https://charts.min.io/"
  chart            = "minio"
  namespace        = var.namespace
  create_namespace = false
  version          = "5.2.0"
  wait             = true
  timeout          = 300

  set { name = "mode";          value = var.mode }
  set { name = "replicas";      value = var.replicas }
  set { name = "rootUser";      value = var.root_user }
  set { name = "rootPassword";  value = var.root_password; type = "string" }
  set { name = "persistence.size"; value = var.storage_size }

  set { name = "ingress.enabled";           value = "true" }
  set { name = "ingress.ingressClassName";  value = "nginx" }
  set { name = "ingress.hosts[0]";          value = var.ingress_host }

  set { name = "consoleIngress.enabled";          value = "true" }
  set { name = "consoleIngress.ingressClassName"; value = "nginx" }
  set { name = "consoleIngress.hosts[0]";         value = var.console_host }

  set { name = "resources.requests.memory"; value = "512Mi" }
  set { name = "resources.limits.memory";   value = "1Gi" }
}
