locals {
  sfx = var.suffix == "" ? "" : "-${var.suffix}"
}

# Private hosted zone associated with the VPC. Only resolvable from inside the VPC.
# An empty zone_name creates no zone and no records, as in the Azure lab: the AD
# estate uses it because its domain controllers are authoritative for the
# forest's DNS, and a private zone of the same name would answer in their place.
resource "aws_route53_zone" "private" {
  count = var.zone_name == "" ? 0 : 1

  name = var.zone_name

  # When true, the provider deletes every record (except NS/SOA) before deleting
  # the zone, so `terraform destroy` never fails with HostedZoneNotEmpty — even
  # if records were added out of band.
  force_destroy = var.force_destroy

  vpc {
    vpc_id = var.vpc_id
  }

  tags = merge(var.tags, { Name = "${var.name_prefix}-private-zone${local.sfx}" })

  # Avoid churn if associations are managed elsewhere later.
  lifecycle {
    ignore_changes = [vpc]
  }
}

# Dynamically generated A records, one per instance. Driven entirely by the
# instance_records map so new instances register automatically.
resource "aws_route53_record" "instance" {
  for_each = var.zone_name == "" ? {} : var.instance_records

  zone_id = aws_route53_zone.private[0].zone_id
  name    = "${each.key}.${var.zone_name}"
  type    = "A"
  ttl     = var.record_ttl
  records = [each.value]
}

# The zone became count-gated (empty zone_name = no zone). Existing estates keep
# their zone: this renames it in state, nothing is recreated.
moved {
  from = aws_route53_zone.private
  to   = aws_route53_zone.private[0]
}
