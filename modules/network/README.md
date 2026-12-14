# Network Module

VPC with one public and one private `/24` per availability zone, an internet gateway, and one fck-nat instance per AZ.

- `az_count = 1` (no HA) or `3` (HA). AZs are the first `az_count` available AZs in the region, sorted by name.
- Public subnets: `cidrsubnet(cidr_block, 8, i)` (e.g. `10.20.0.0/24`). Private subnets: `cidrsubnet(cidr_block, 8, i + 10)` (e.g. `10.20.10.0/24`).
- Each AZ has its own private route table; its `0.0.0.0/0` route goes to that AZ's NAT instance.
- `private_subnet_ids` is only returned once the NAT instances exist, so anything launched into those subnets has egress on first boot.

## Inputs

| Name | Description | Type |
|------|-------------|------|
| `name` | Prefix for resource names (the cluster name) | `string` |
| `cidr_block` | VPC CIDR | `string` |
| `az_count` | 1 or 3 | `number` |

## Outputs

- `vpc_id`
- `private_subnet_ids`
- `availability_zones`
