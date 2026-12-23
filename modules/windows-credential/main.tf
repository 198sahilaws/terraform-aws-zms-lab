# The Windows admin password, kept OUT of user-data (decision D5).
#
# On Azure the platform creates the local admin from the VM's admin_password,
# so the password is never in custom data. EC2 has no such setting, so the
# Windows first-boot scripts used to carry the password inline, readable by
# anyone with ec2:DescribeInstanceAttribute in the account and by any process
# on the host (IMDS). Now:
#
#   * this secret holds ONLY the admin password (not the consolidated Ansible
#     secret, which also holds the SSH key, DSRM and database passwords);
#   * the Windows instances (workloads and the Windows bastion) get their own
#     instance role, which may read this one secret and nothing else beyond
#     the usual SSM core permissions;
#   * the first-boot script reads it with Get-SECSecretValue (AWS Tools for
#     PowerShell ship on the Amazon Windows AMIs) and creates the account.
#
# The Linux hosts keep the shared role from modules/deployment, which cannot
# read this secret.

data "aws_partition" "current" {}

locals {
  sfx = var.suffix == "" ? "" : "-${var.suffix}"
}

resource "aws_secretsmanager_secret" "admin" {
  name                    = "${var.name_prefix}-windows-admin${local.sfx}"
  description             = "Windows local admin password, read at first boot by the Windows instances' role."
  recovery_window_in_days = var.recovery_window_in_days

  tags = merge(var.tags, { Name = "${var.name_prefix}-windows-admin${local.sfx}" })
}

resource "aws_secretsmanager_secret_version" "admin" {
  secret_id     = aws_secretsmanager_secret.admin.id
  secret_string = var.admin_password
}

data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "windows" {
  name               = "${var.name_prefix}-windows-instance-role${local.sfx}"
  assume_role_policy = data.aws_iam_policy_document.assume.json

  tags = merge(var.tags, { Name = "${var.name_prefix}-windows-instance-role${local.sfx}" })
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.windows.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

data "aws_iam_policy_document" "read_admin_secret" {
  statement {
    sid       = "ReadWindowsAdminPassword"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.admin.arn]
  }
}

resource "aws_iam_role_policy" "read_admin_secret" {
  name   = "${var.name_prefix}-windows-admin-read${local.sfx}"
  role   = aws_iam_role.windows.id
  policy = data.aws_iam_policy_document.read_admin_secret.json
}

# Same scoped artifact read as the shared role (modules/deployment), so the
# Windows hosts lose nothing by moving to their own role.
data "aws_iam_policy_document" "artifact_read" {
  count = var.artifact_bucket != "" ? 1 : 0

  statement {
    sid       = "ListArtifactBucket"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = ["arn:${data.aws_partition.current.partition}:s3:::${var.artifact_bucket}"]
  }

  statement {
    sid       = "ReadArtifacts"
    actions   = ["s3:GetObject"]
    resources = ["arn:${data.aws_partition.current.partition}:s3:::${var.artifact_bucket}/*"]
  }
}

resource "aws_iam_role_policy" "artifact_read" {
  count  = var.artifact_bucket != "" ? 1 : 0
  name   = "${var.name_prefix}-windows-artifact-read${local.sfx}"
  role   = aws_iam_role.windows.id
  policy = data.aws_iam_policy_document.artifact_read[0].json
}

resource "aws_iam_instance_profile" "windows" {
  name = "${var.name_prefix}-windows-instance-profile${local.sfx}"
  role = aws_iam_role.windows.name

  tags = merge(var.tags, { Name = "${var.name_prefix}-windows-instance-profile${local.sfx}" })
}
