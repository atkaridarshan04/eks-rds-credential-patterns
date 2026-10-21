variable "external_secrets_namespace" {
  type    = string
  default = "external-secrets"
}

variable "external_secrets_service_account" {
  description = "Must match the service_account passed to the external-secrets pod-identity-role module in the root config."
  type        = string
  default     = "external-secrets"
}

variable "external_secrets_chart_version" {
  type    = string
  default = "0.10.7"
}

variable "reloader_chart_version" {
  type    = string
  default = "2.2.18"
}

variable "aws_region" {
  type = string
}
