variable "name_prefix" {
  type = string
}

variable "aws_region" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "public_subnet_ids" {
  type = list(string)
}

variable "private_subnet_ids" {
  type = list(string)
}

variable "container_image" {
  type        = string
  description = "Container image for ECS service"
}

variable "container_port" {
  type    = number
  default = 80
}

variable "desired_count" {
  type    = number
  default = 1
}

variable "cpu" {
  type    = number
  default = 256
}

variable "memory" {
  type    = number
  default = 512
}

variable "enable_oneagent_sidecar" {
  type        = bool
  description = "Enable Dynatrace OneAgent sidecar for ECS tasks"
  default     = false
}

variable "dynatrace_secret_arn" {
  type        = string
  description = "Secrets Manager ARN containing Dynatrace API token"
  default     = ""
}

variable "dynatrace_api_url_parameter" {
  type        = string
  description = "SSM parameter name containing Dynatrace environment API URL"
  default     = ""
}

variable "oneagent_image" {
  type        = string
  description = "Container image for Dynatrace OneAgent sidecar"
  default     = ""
}

variable "tags" {
  type    = map(string)
  default = {}
}