output "cluster_name" {
  value = module.eks.cluster_name
}

output "cluster_endpoint" {
  value = module.eks.cluster_endpoint
}

output "rds_endpoint" {
  value = module.rds.endpoint
}

output "role_secret_arns" {
  description = "Secrets Manager ARN per role key (e.g. \"appdb_app\") - what you point an ExternalSecret at."
  value       = module.db_credentials.role_secret_arns
}

output "external_secrets_pod_identity_role_arn" {
  value = module.external_secrets_pod_identity.role_arn
}
