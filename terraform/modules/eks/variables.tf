variable "cluster_name" {
  type = string
}

variable "kubernetes_version" {
  type    = string
  default = "1.36"
}

variable "vpc_id" {
  type = string
}

variable "subnet_ids" {
  description = "Private subnets for worker nodes."
  type        = list(string)
}

variable "control_plane_subnet_ids" {
  description = "Intra subnets reserved for the EKS control plane's cross-account ENIs."
  type        = list(string)
}

variable "node_instance_types" {
  type    = list(string)
  default = ["t3.medium"]
}

variable "node_min_size" {
  type    = number
  default = 1
}

variable "node_max_size" {
  type    = number
  default = 3
}

variable "node_desired_size" {
  type    = number
  default = 2
}

variable "tags" {
  type    = map(string)
  default = {}
}
