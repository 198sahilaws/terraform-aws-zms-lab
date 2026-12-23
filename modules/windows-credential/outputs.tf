output "secret_arn" {
  description = "ARN of the secret holding only the Windows admin password."
  value       = aws_secretsmanager_secret.admin.arn
}

output "instance_profile_name" {
  description = "Instance profile for the Windows instances: SSM core plus read of the admin secret."
  value       = aws_iam_instance_profile.windows.name
}

# The version, so a consumer can depend on the password being stored before an
# instance boots and asks for it.
output "secret_version_id" {
  description = "Version ID of the stored password."
  value       = aws_secretsmanager_secret_version.admin.version_id
}

output "secret_name" {
  description = "Name of the Windows admin password secret (aws secretsmanager get-secret-value --secret-id <name>)."
  value       = aws_secretsmanager_secret.admin.name
}
