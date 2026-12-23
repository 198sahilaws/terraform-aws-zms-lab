# The naming module is the single source of truth for resource names and tags.
# It owns no AWS resources; it only computes values consumed by every other
# module so naming and tagging stay consistent and overridable from one place.

locals {
  # Base name segment: "{prefix}-{environment}". Consumers append
  # "-{component}-{suffix}" to produce the full "{prefix}-{environment}-{component}-{suffix}"
  # convention, e.g. "zms-dev-vpc" or "zms-dev-linux-amazon".
  base_name = lower("${var.name_prefix}-${var.environment}")

  # Standard tags every resource receives. Custom `var.tags` override these on
  # key collision via the merge() below -- except ManagedBy.
  #
  # TAG CONTRACT (same keys and values as the Azure lab, zms-azure-terraform-lab):
  #   every resource   Environment, Owner, Project, ManagedBy=Terraform, CostCenter
  #   Linux workload   OS=linux, Distro=<ubuntu|rhel|sles|amazon>, Role,
  #                    OSVersion (rhel and sles; amazon and ubuntu set none)
  #   Windows workload OS=windows, Role, Domain_Controller=Enabled on dc/adc/rodc,
  #                    ADDomain / ADNetBIOS when the deployment publishes them
  #   control node     OS=linux, Role=ansible-control (no Distro)
  #   Linux bastion    Role=bastion (no OS: never in os_linux)
  #   Windows bastion  OS=bastion, Role=bastion (never in os_windows)
  #   ring-fencing     AppEnv=<ring> on ring hosts, AppEnv=shared on the
  #                    control node and bastion
  # Name is the one AWS-only addition: it is how EC2 shows a resource name,
  # which Azure carries in the resource itself.
  standard_tags = {
    Environment = var.environment
    Owner       = var.owner
    Project     = var.project
    ManagedBy   = "Terraform"
    CostCenter  = var.cost_center
  }

  # ManagedBy is re-asserted last: it is a contract value (inventory/aws_ec2.yml
  # filters on it), and a caller-supplied tag must not be able to change it.
  tags = merge(local.standard_tags, var.tags, { ManagedBy = "Terraform" })
}
