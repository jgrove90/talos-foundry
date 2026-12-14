# One fck-nat instance per AZ (ADR 003, ADR 010). Each is a self-healing ASG of
# one (ha_mode) and owns the default route of its AZ's private route table, so
# losing an AZ only takes out that AZ's egress.
module "fck_nat" {
  source = "git::https://github.com/RaJiska/terraform-aws-fck-nat.git?ref=v1.6.1"
  count  = var.az_count

  name      = "${var.name}-nat-${count.index}"
  vpc_id    = aws_vpc.this.id
  subnet_id = aws_subnet.public[count.index].id

  update_route_tables = true
  route_tables_ids    = { private = aws_route_table.private[count.index].id }
}
