locals {
  sfx = var.suffix == "" ? "" : "-${var.suffix}"
  # Only grant secret reads for the ARN that was actually provided.
  readable_secret_arns = compact([var.secret_arn])
}

data "aws_partition" "current" {}

# Resolve the control-node AMI region-agnostically from an SSM public parameter.
data "aws_ssm_parameter" "ami" {
  name = var.ami_ssm_parameter
}

#############################
# Security group (private; admin SSH from the bastion only)
#############################

resource "aws_security_group" "control" {
  name        = "${var.name_prefix}-ansible-control-sg${local.sfx}"
  description = "Ansible control node: all inbound from the VPC, all outbound"
  vpc_id      = var.vpc_id

  # Allow ALL inbound from within the VPC (every subnet range): admin SSH from a
  # bastion, etc. Non-VPC inbound is dropped by the default deny; the control node
  # has no public IP and is also reachable via SSM Session Manager. The bastions
  # keep their own admin-CIDR-locked SGs and are excluded from this rule.
  ingress {
    description = "All inbound from within the VPC"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    description = "All outbound to anywhere (push to managed hosts, pull repos, reach AWS endpoints)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.tags, { Name = "${var.name_prefix}-ansible-control-sg${local.sfx}" })
}

#############################
# IAM — dynamic inventory (EC2 read) + scoped secrets read + SSM core
#############################

data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "control" {
  name               = "${var.name_prefix}-ansible-control-role${local.sfx}"
  assume_role_policy = data.aws_iam_policy_document.assume.json

  tags = merge(var.tags, { Name = "${var.name_prefix}-ansible-control-role${local.sfx}" })
}

# Read-only EC2 for the amazon.aws.aws_ec2 dynamic inventory plugin.
data "aws_iam_policy_document" "inventory" {
  statement {
    sid = "Ec2InventoryRead"
    actions = [
      "ec2:DescribeInstances",
      "ec2:DescribeTags",
      "ec2:DescribeRegions",
      "ec2:DescribeInstanceAttribute",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "inventory" {
  name   = "${var.name_prefix}-ec2-inventory-read${local.sfx}"
  role   = aws_iam_role.control.id
  policy = data.aws_iam_policy_document.inventory.json
}

# Scoped read of exactly the secrets the control node needs.
#
# Gated on the (plan-known) `attach_secrets_policy` flag — the secret ARN is
# resolved from the secrets module and is unknown until apply, so it cannot
# drive `count`. That is also why the flag DEFAULTS TO FALSE: an IAM statement
# whose `resources` list is empty is rejected at apply with
#   MalformedPolicyDocument: Policy statement must contain resources
# and `compact([""])` is exactly that. With the flag defaulting to true and
# `secret_arn` defaulting to "", the one path that broke was standalone use
# with no secret — precisely backwards from what the variable promised. Both
# estate modules now opt in explicitly, because both always pass a real ARN.
#
# The precondition catches the remaining combination (flag true, ARN empty).
# It is evaluated at apply, which is the earliest the ARN is known, and turns
# an opaque AWS API error into a sentence that says what to do about it.
data "aws_iam_policy_document" "secrets" {
  count = var.attach_secrets_policy ? 1 : 0

  statement {
    sid       = "SecretsRead"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = local.readable_secret_arns
  }
}

resource "aws_iam_role_policy" "secrets" {
  count  = var.attach_secrets_policy ? 1 : 0
  name   = "${var.name_prefix}-secrets-read${local.sfx}"
  role   = aws_iam_role.control.id
  policy = data.aws_iam_policy_document.secrets[0].json

  lifecycle {
    precondition {
      condition     = length(local.readable_secret_arns) > 0
      error_message = "attach_secrets_policy is true but secret_arn is empty, which would render an IAM statement with no resources (MalformedPolicyDocument). Either pass a secret ARN or set attach_secrets_policy = false."
    }
  }
}

# Session Manager access (the control node is private; reach it without SSH).
resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.control.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "control" {
  name = "${var.name_prefix}-ansible-control-profile${local.sfx}"
  role = aws_iam_role.control.name

  tags = merge(var.tags, { Name = "${var.name_prefix}-ansible-control-profile${local.sfx}" })
}

#############################
# Control node instance (single root volume — see the note below the resource)
#############################

resource "aws_instance" "control" {
  ami                         = data.aws_ssm_parameter.ami.value
  instance_type               = var.instance_type
  subnet_id                   = var.subnet_id
  key_name                    = var.key_name
  iam_instance_profile        = aws_iam_instance_profile.control.name
  vpc_security_group_ids      = [aws_security_group.control.id]
  associate_public_ip_address = false

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = var.root_volume_size
    encrypted   = true
    kms_key_id  = var.kms_key_id
    tags        = merge(var.tags, { Name = "${var.name_prefix}-ansible-control-root${local.sfx}" })
  }

  # Without this, editing cloud-init.yaml updates the user_data ATTRIBUTE in
  # place and leaves the running instance untouched — cloud-init only executes
  # user-data on first boot, so the fix appears to apply cleanly and changes
  # nothing on the box. Replacing the node is the only way a bootstrap edit
  # takes effect. The control node holds no state worth keeping (the repo is
  # re-cloned, the SSH key comes from Secrets Manager), so replacement is safe.
  user_data_replace_on_change = true

  user_data = templatefile("${path.module}/cloud-init.yaml", {
    control_repo_url    = var.control_repo_url
    control_repo_branch = var.control_repo_branch
    reconverge_minutes  = var.reconverge_minutes
    aws_region          = var.aws_region
    secret_name         = var.secret_name
    secret_arn          = var.secret_arn
    estate_tag          = var.estate_tag
  })

  tags = merge(var.tags, {
    Name = "${var.name_prefix}-ansible-control${local.sfx}"
    Role = "ansible-control"
  })

  lifecycle {
    # `ami` is sourced from an SSM public parameter, which is re-read on every
    # plan and is ForceNew. Without this, the day AWS republishes the "latest"
    # parameter an unrelated `terraform apply` proposes destroying and
    # rebuilding this node. Picking up a newer AMI is now opt-in:
    #   terraform apply -replace='module.estate.module.ansible_control[0].aws_instance.control'
    ignore_changes = [ami]
  }
}

# REMOVED 2026-10-15: `aws_ebs_volume.repos` + `aws_volume_attachment.repos`.
#
# The volume was created, attached at /dev/sdf, and then never formatted or
# mounted — cloud-init.yaml contained no mkfs, no disk_setup and no mounts —
# so it cost money and held nothing, while four variable descriptions and the
# README claimed the control repo lived on it at /srv/repos. It never did.
# CONTROL_REPO_DIR has always been /opt/control-repo on the root volume.
#
# Deleted rather than mounted because there is nothing here worth persisting:
# /opt/control-repo is a plain `git clone` of the Ansible repo and the SSH key
# comes from Secrets Manager, which is the same reasoning that makes
# `user_data_replace_on_change = true` safe above.
#
# Applying this destroys the existing volume. It has no filesystem, so there
# is no data to evacuate first.
