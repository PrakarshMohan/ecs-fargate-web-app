# variables.tf
# Input values you can change without editing the rest of the code.

variable "aws_region" {
  description = "AWS region to deploy into"
  type        = string
  default     = "ap-south-1" # Mumbai
}

variable "project_name" {
  description = "Prefix used to name all resources in this project"
  type        = string
  default     = "ecs-app"
}

variable "vpc_cidr" {
  description = "CIDR block (the private IP range) for the whole VPC"
  type        = string
  default     = "10.0.0.0/16"
}
