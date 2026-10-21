locals {
  name = var.project_name

  tags = merge(var.tags, {
    Project   = var.project_name
    ManagedBy = "Terraform"
  })
}
