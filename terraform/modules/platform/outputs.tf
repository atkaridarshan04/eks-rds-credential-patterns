output "cluster_secret_store_name" {
  value = "aws-secrets-manager"
}

output "external_secrets_namespace" {
  value = kubernetes_namespace_v1.external_secrets.metadata[0].name
}
