variable "name" {
  description = "Name for the IAM role (also used to derive the inline policy name)."
  type        = string
}

variable "cluster_name" {
  type = string
}

variable "namespace" {
  description = "Kubernetes namespace of the service account this role is associated with."
  type        = string
}

variable "service_account" {
  description = "Kubernetes service account name this role is associated with."
  type        = string
}

variable "policy_json" {
  description = "Inline IAM policy document (JSON) granting this role exactly the permissions it needs. Keep it scoped to specific ARNs, not wildcards."
  type        = string
}

variable "managed_policy_arns" {
  description = "Additional AWS-managed policy ARNs to attach, if any."
  type        = list(string)
  default     = []
}

variable "tags" {
  type    = map(string)
  default = {}
}
