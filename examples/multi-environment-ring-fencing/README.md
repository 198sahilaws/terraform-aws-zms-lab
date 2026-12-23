# multi-environment-ring-fencing

The same three-tier service desk, built two or three times over, each copy in its
own subnets behind its own security group and unable to reach the others.

Where `examples/web-app` builds one three-tier stack, this builds N of them
and puts a wall between them. The interesting part is not the replication — it
is that the walls are made of exactly one thing, and you can see what that thing
is by reading a single line of Terraform.

## What gets built

Per ring (the default is three: `prod`, `uat`, `dev`):

| host | role | what runs on it |
|---|---|---|
| `{ring}-web` | `web` | Service Desk frontend, `:8090` |
| `{ring}-middleware` | `middleware` | Service Desk business logic, `:8091` |
| `{ring}-db` | `db` | MySQL, `:3306` |
| `{ring}-client` | `client` | `sd-traffic` load generator — not a tier |

Shared across every ring:

| host | what it is |
|---|---|
| bastion | Ubuntu, in the shared public subnet, SSH from `bastion_allowed_cidrs` |
| ansible-control | private, in the shared management subnet, converges every ring |

Three rings is 14 instances. Two rings is 10.

## Address plan

One VPC, `10.90.0.0/16` by default, carved into `/20` supernets. The shared
admin block is supernet 0; each ring takes the next one in list order.

| block | supernet | web | middleware | db | client |
|---|---|---|---|---|---|
| shared | `10.90.0.0/20` | public `10.90.0.0/24`, management `10.90.8.0/24` | | | |
| `prod` | `10.90.16.0/20` | `10.90.16.0/24` | `10.90.17.0/24` | `10.90.18.0/24` | `10.90.19.0/24` |
| `uat` | `10.90.32.0/20` | `10.90.32.0/24` | `10.90.33.0/24` | `10.90.34.0/24` | `10.90.35.0/24` |
| `dev` | `10.90.48.0/20` | `10.90.48.0/24` | `10.90.49.0/24` | `10.90.50.0/24` | `10.90.51.0/24` |

Subnet names carry the ring, so the console is readable without this table:
`zms-ringfence-prod-middleware-eu-west-3a-a1b2c3`.

## How the fence actually works

Routing is flat. Every subnet in the VPC has a route to every other subnet —
there is no NACL, no transit gateway, no separate VPC. **The only thing
separating the rings is one security group per ring and distro** (one per ring
with the all-Ubuntu default), and the only reason those security groups differ
is one argument:

```hcl
module "compute_ubuntu" {
  for_each = local.environments_by_name
  ...
  vpc_cidr      = module.network.environment_cidrs[each.key]  # the ring's /20
  trusted_cidrs = module.network.shared_cidrs                 # bastion + control node
}
```

Every compute module (`compute-ubuntu`, and `compute-amazonlinux`, `compute-rhel`
and `compute-sles` for tiers `tier_os` puts on those distros, each called the same
way) reads `vpc_cidr` in exactly one place — the CIDR list on its single
all-inbound ingress rule. Hand it `10.90.16.0/20` instead of
`10.90.0.0/16` and the ring only accepts traffic from itself. `trusted_cidrs`
re-admits the shared public and management ranges, without which the bastion
could not SSH in and Ansible could not converge anything.

This is deliberately the crudest fence that works. Within a ring all four hosts
can reach each other on all ports, exactly as in `web-app` today; across rings,
nothing. Per-tier port-level microsegmentation (web may reach middleware on 8091
and nothing else) is a strictly harder problem and is not what this deployment
demonstrates.

### Proving it

From the control node, or from any `prod` host:

```bash
nc -vz -w 5 <prod-middleware-ip> 8091   # succeeds
nc -vz -w 5 <uat-middleware-ip>  8091   # must TIME OUT
```

The distinction matters. A timeout means the packet was dropped by the security
group — the fence held. A fast `Connection refused` would mean the packet
arrived and merely found no listener, which is not a fence at all. The
`fence_test` output prints both commands with the real IPs filled in.

## Choosing the rings

Set them in `terraform.tfvars`:

```hcl
environments = [
  { name = "prod" },
  { name = "uat" },
  { name = "dev" },
]
```

Two minimum, three maximum. Names must be 2–12 lowercase alphanumeric characters
— they become the `AppEnv` tag, part of every subnet and instance name, and a
DNS label, so no hyphens or underscores. They need not be prod/uat/dev:
`blue`/`green` or `tenanta`/`tenantb` work identically.

Each entry takes two optional fields:

```hcl
{ name = "dev", instance_type = "t3.small", cidr = "10.90.96.0/20" }
```

`instance_type` applies to that ring's four hosts only, so a dev ring can run
small. `cidr` pins the ring's supernet instead of deriving it from list position.

**List position picks the address block, so the list is append-only.** Appending
a ring is safe. Reordering or removing one renumbers every ring after it, which
replaces its subnets and therefore every instance in them. Pin `cidr` on each
ring if you need to reorder freely.

## The `AppEnv` tag, and the one thing Terraform cannot finish

Rings are tagged `AppEnv=prod`, **not** `Environment=prod`.

`Environment` is already taken: it is the estate's identity. `modules/naming`
writes it into the provider's `default_tags`, and the Ansible control node
receives it as `ANSIBLE_ESTATE`, which is the filter `inventory/aws_ec2.yml`
uses to decide which instances belong to it. If the ring hosts were tagged
`Environment=prod` while the control node was tagged `Environment=ringfence`,
the control node's inventory would come back **empty** and nothing would ever
converge.

Hence the second tag axis. The cost is that the Ansible repo does not know about
it yet:

> **ACTION REQUIRED in `ZMS-AWS-Ansible-2`** — add to `keyed_groups` in
> `inventory/aws_ec2.yml`:
>
> ```yaml
> - key: tags['AppEnv']
>   prefix: appenv
>   separator: "_"
> ```

Until that lands, the estate builds, converges and is correctly fenced — but the
groups `appenv_prod`, `appenv_uat`, `appenv_dev` do not exist, so every play runs
against every ring at once. With it, `role_web:&appenv_prod` is a single host and
you can converge one ring in isolation.

## What is fixed here

The tier list. It is simultaneously the subnet layout, the machine count, the
`Role` tags and therefore the Ansible playbook selection — changing it changes
what this deployment *is*. If you need a different shape, copy the directory
(main README, Building your own shape).

Each tier's distro is yours to pick with `tier_os` (Amazon Linux, Ubuntu, RHEL
or SLES; Ubuntu by default), as in the Azure lab, but it applies to that tier in
**every** ring, so the rings stay identical apart from the environment. The db
tier gets Oracle MySQL on Ubuntu and MariaDB on the others; the Service Desk
plays run on any of them. Changing a tier's distro replaces that tier's host in
every ring.

One bastion and one control node, shared, likewise. Per-ring control nodes would
mean three secrets, three converges and three copies of the cloud-init surface
that is already the most fragile part of this lab.

There is also **one key pair and one Secrets Manager secret for the whole
estate**. The rings are separated at the network layer, not by credential —
`prod` and `dev` share a MySQL root password. That is a deliberate scope
boundary, not an oversight: this deployment is about network ring-fencing. Do
not read it as a model for credential separation.

## Running it

```bash
cd examples/multi-environment-ring-fencing
cp terraform.tfvars.example terraform.tfvars   # or edit the one already here
# set bastion_allowed_cidrs to your admin IP — as shipped it is not a valid
# CIDR, so plan will refuse until you change it
terraform init
terraform plan
terraform apply
```

State is local to this directory, as it is for every deployment, so this estate
can be applied and destroyed without touching `adds`, `web-app` or `web-app-adds`.
`vpc_cidr` defaults to `10.90.0.0/16`, which does not overlap them
(`web-app` 10.191, `adds` 10.192, `web-app-adds` 10.193).

After apply, read `connection-details.txt` in this directory — every host grouped
by ring, with the commands to reach each one and to test the fence.

## Modules this uses

| module | why it exists |
|---|---|
| `modules/network-ringfence` | sibling of `modules/network`; supernet-per-ring layout instead of tier-per-AZ |
| `modules/estate-ringfenced` | sibling of `modules/estate`; instantiates one compute module per ring for each distro `tier_os` uses (`compute-ubuntu` alone by default) |
| `modules/compute-ubuntu` (and `-amazonlinux`, `-rhel`, `-sles`) | **shared** — takes a `hosts` map keyed by host name (one host per tier here, keyed by the tier: `web`, `middleware`, `db`, `client`), and `trusted_cidrs` (default `[]`) to re-admit the shared admin plane. The switch from position keys to tier keys is covered by `moved` blocks in `main.tf`, so existing rings are renamed in state, not rebuilt |

The two new modules are siblings rather than new flags on the originals. That is
honest duplication: parameterising `modules/estate` to support both shapes would
have put a plan diff in front of three working deployments to serve one new one.
