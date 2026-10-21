variable "project" {
  description = "Prefix used for Secrets Manager secret names, e.g. \"eks-rds-credential-patterns\"."
  type        = string
}

variable "cluster_name" {
  type = string
}

variable "namespace" {
  description = "Kubernetes namespace the bootstrap Job and its service account run in."
  type        = string
  default     = "db-bootstrap"
}

variable "rds_endpoint" {
  type = string
}

variable "rds_port" {
  type    = number
  default = 5432
}

variable "rds_master_secret_arn" {
  description = "ARN of the AWS-managed master user secret on the RDS instance (aws_db_instance.master_user_secret[0].secret_arn)."
  type        = string
}

variable "databases" {
  description = <<-EOT
    One entry per logical database/service. For each entry this module provisions
    a migrator role (owns the database, runs DDL/migrations) and an app role
    (DML-only, used by the running application) - never the RDS master.
  EOT
  type = map(object({
    name          = string
    migrator_role = string
    app_role      = string
  }))
}

variable "password_versions" {
  description = <<-EOT
    Bump the value for a given role key (e.g. "appdb_migrator", "appdb_app") to force
    that credential to rotate on the next apply. Terraform regenerates the password,
    writes the new Secrets Manager version, and the bootstrap Job re-ALTERs the role.
  EOT
  type        = map(number)
  default     = {}
}

variable "bootstrap_image" {
  description = "Container image for the bootstrap Job (see terraform/modules/db-credentials/image)."
  type        = string
}

variable "tags" {
  type    = map(string)
  default = {}
}
