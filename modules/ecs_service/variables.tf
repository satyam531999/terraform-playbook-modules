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

variable "enable_dynatrace_otel" {
  type        = bool
  description = "Enable Dynatrace OTLP export for the ECS application container"
  default     = false
}

variable "dynatrace_secret_arn" {
  type        = string
  description = "Secrets Manager ARN containing Dynatrace token for OTLP export"
  default     = ""
}

variable "dynatrace_otlp_endpoint" {
  type        = string
  description = "Dynatrace OTLP endpoint, for example https://tenant.live.dynatrace.com/api/v2/otlp"
  default     = ""
}

variable "tags" {
  type    = map(string)
  default = {}
}