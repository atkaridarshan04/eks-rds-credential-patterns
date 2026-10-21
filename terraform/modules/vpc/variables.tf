variable "name" {
  description = "Name prefix for the VPC and its subnets."
  type        = string
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC."
  type        = string
  default     = "10.20.0.0/16"
}

variable "az_count" {
  description = "Number of availability zones to spread subnets across."
  type        = number
  default     = 2
}

variable "cluster_name" {
  description = "EKS cluster name, used to tag subnets for ALB/NLB and internal-LB discovery."
  type        = string
}

variable "tags" {
  description = "Tags applied to all resources created by this module."
  type        = map(string)
  default     = {}
}
