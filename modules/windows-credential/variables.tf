variable "name_prefix" {
  description = "Prefix for every resource name."
  type        = string
}

variable "suffix" {
  description = "Random stack suffix appended to every name (empty for none)."
  type        = string
  default     = ""
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}

variable "admin_password" {
  description = "The Windows local admin password (windows_admin_password)."
  type        = string
  sensitive   = true
}

variable "artifact_bucket" {
  description = "Optional S3 artifact bucket the Windows hosts may read, as with the shared instance role. Empty: none."
  type        = string
  default     = ""
}

variable "recovery_window_in_days" {
  description = "Secrets Manager recovery window on delete (0 deletes at once)."
  type        = number
  default     = 7
}
