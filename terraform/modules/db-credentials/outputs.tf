output "role_secret_arns" {
  description = "Map of role key (e.g. \"appdb_app\") to the Secrets Manager ARN holding its credential."
  value       = { for key, s in aws_secretsmanager_secret.this : key => s.arn }
}

output "role_specs" {
  value = local.role_specs
}
