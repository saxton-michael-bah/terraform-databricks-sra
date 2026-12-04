variable "aws_assume_partition" {
  description = "AWS partition to use for assume role policies"
  type        = string
  default     = "aws"
}

variable "databricks_account_id" {
  description = "ID of the Databricks account."
  type        = string
}

variable "resource_prefix" {
  description = "Prefix for the resource names."
  type        = string
}

variable "cmk_admin_arn" {
  description = "ARN of the principal that administers the audit log CMK."
  type        = string
}

variable "log_archive_after_days" {
  description = "Days after which audit log objects move to S3 Glacier Instant Retrieval."
  type        = number
  default     = 90
}

variable "log_retention_days" {
  description = "Days audit log objects are kept before S3 deletes them."
  type        = number
  default     = 365
}

variable "noncurrent_version_expiration_days" {
  description = "Days a noncurrent audit log object version is kept before S3 deletes it."
  type        = number
  default     = 90
}

variable "s3_force_destroy" {
  description = "Whether terraform destroy may delete the audit log bucket while it still contains objects."
  type        = bool
  default     = false
}
