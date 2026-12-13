module "network" {
  source = "../../../modules/network"

  name            = var.name
  region          = var.region
  vpc_cidr        = var.vpc_cidr
  public_subnets  = var.public_subnets
  private_subnets = var.private_subnets
  db_subnets      = var.db_subnets
  rds_access      = { for k, db in var.databases : k => db.node_group }

  nlb_availability_zone = var.nlb_availability_zone
}
