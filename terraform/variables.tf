variable "aws_region" {
  description = "USA region to deploy into (us-east-2 = Ohio)."
  type        = string
  default     = "us-east-2"
}

variable "project_name" {
  description = "Name prefix used for every resource."
  type        = string
  default     = "bluegreen"
}


variable "container_port" {
  description = "Port the FastAPI container listens on."
  type        = number
  default     = 8000
}

variable "desired_count" {
  description = "How many Fargate tasks to run."
  type        = number
  default     = 2
}

variable "alert_email" {
  description = <<-EOT
    Where CloudWatch alarms are emailed. Leave "" to create the alarms without
    sending anything anywhere. If you do set it, AWS emails you a confirmation
    link once - click it, or you will never receive an alert.
  EOT
  type        = string
  default     = ""
}

variable "image_tag" {
  description = "ECR image tag used for the very first task definition."
  type        = string
  default     = "latest"
}

variable "github_repo" {
  description = "GitHub repository for OIDC (format: owner/repo)"
  type        = string
  default     = "mrityunjay-genai/bluegreen_test"
}
