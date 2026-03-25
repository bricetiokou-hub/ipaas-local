resource "helm_release" "flink_operator" {
  name             = "flink-kubernetes-operator"
  repository       = "https://downloads.apache.org/flink/flink-kubernetes-operator-1.10.0/"
  chart            = "flink-kubernetes-operator"
  namespace        = var.namespace
  create_namespace = false
  wait             = true
  timeout          = 300
  version          = "1.10.0"

  set { name = "webhook.create";             value = "true" }
  set { name = "resources.requests.memory";  value = "256Mi" }
  set { name = "resources.limits.memory";    value = "512Mi" }
}

# FlinkDeployment (session cluster)
resource "kubectl_manifest" "flink_service_account" {
  yaml_body = templatefile("${path.module}/templates/flink-rbac.yaml.tpl", {
    namespace = var.namespace
  })
}

resource "kubectl_manifest" "flink_session_cluster" {
  yaml_body = templatefile("${path.module}/templates/flink-session-cluster.yaml.tpl", {
    namespace    = var.namespace
    ingress_host = var.ingress_host
  })
  depends_on = [helm_release.flink_operator, kubectl_manifest.flink_service_account]
}
