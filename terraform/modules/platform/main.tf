resource "kubernetes_namespace_v1" "external_secrets" {
  metadata {
    name = var.external_secrets_namespace
  }
}

# Must match the service_account the external_secrets_pod_identity role (root main.tf) is associated with.
resource "helm_release" "external_secrets" {
  name       = "external-secrets"
  repository = "https://charts.external-secrets.io"
  chart      = "external-secrets"
  version    = var.external_secrets_chart_version
  namespace  = kubernetes_namespace_v1.external_secrets.metadata[0].name

  set {
    name  = "serviceAccount.name"
    value = var.external_secrets_service_account
  }
}

resource "helm_release" "reloader" {
  name       = "reloader"
  repository = "https://stakater.github.io/stakater-charts"
  chart      = "reloader"
  version    = var.reloader_chart_version
  namespace  = kubernetes_namespace_v1.external_secrets.metadata[0].name

  # Workloads opt in via the reloader.stakater.com/auto: "true" annotation.
  set {
    name  = "reloader.watchGlobally"
    value = "true"
  }
}

# kubectl_manifest, not kubernetes_manifest: the latter needs this CRD to already exist at plan time.
resource "kubectl_manifest" "cluster_secret_store" {
  yaml_body = <<-YAML
    apiVersion: external-secrets.io/v1beta1
    kind: ClusterSecretStore
    metadata:
      name: aws-secrets-manager
    spec:
      provider:
        aws:
          service: SecretsManager
          region: ${var.aws_region}
  YAML

  depends_on = [helm_release.external_secrets]
}
