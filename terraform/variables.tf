variable "aws_region" {
  type    = string
  default = "ap-south-1"
}

variable "project_name" {
  description = "Base name used for the VPC, EKS cluster, RDS instance, and all derived resource/role names."
  type        = string
  default     = "eks-rds-credential-patterns"
}

variable "tags" {
  type    = map(string)
  default = {}
}

variable "bootstrap_image" {
  description = "Image reference for the db-credentials bootstrap Job (see terraform/modules/db-credentials/image)."
  type        = string
}

variable "databases" {
  description = "One entry per logical database/service. Each gets a migrator role (owns it, runs DDL) and an app role (DML-only)."
  type = map(object({
    name          = string
    migrator_role = string
    app_role      = string
  }))
  default = {
    appdb = {
      name          = "appdb"
      migrator_role = "appdb_migrator"
      app_role      = "appdb_app"
    }
  }
}

variable "password_versions" {
  description = "Bump a role key's value to rotate that credential on the next apply. In practice this is set by the scheduled rotation workflow (see .github/workflows/rotate-credentials.yml), not edited by hand."
  type        = map(number)
  default     = {}
}

variable "external_secrets_namespace" {
  type    = string
  default = "external-secrets"
}
