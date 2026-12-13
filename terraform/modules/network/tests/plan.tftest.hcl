# AWS 에 접속하지 않는 plan. terraform init -backend=false && terraform test
mock_provider "aws" {}

variables {
  name            = "maemusae"
  region          = "ap-northeast-2"
  vpc_cidr        = "10.50.0.0/16"
  public_subnets  = { "ap-northeast-2a" = "10.50.200.0/24", "ap-northeast-2c" = "10.50.201.0/24" }
  private_subnets = { "ap-northeast-2a" = "10.50.0.0/20", "ap-northeast-2c" = "10.50.16.0/20" }
  db_subnets      = { "ap-northeast-2a" = "10.50.100.0/24", "ap-northeast-2c" = "10.50.101.0/24" }
  rds_access      = { service = "app", ops = "ops" }

  nlb_availability_zone = "ap-northeast-2a"
}

# route 는 계산 값이라 plan 에서는 알 수 없다. mock provider 로 apply 한다
run "always_on_network" {
  command = apply

  assert {
    condition     = length(aws_route_table.private.route) == 0
    error_message = "private 라우팅 테이블에 기본 경로가 없다. NAT 경로는 20-eks 가 더한다"
  }

  assert {
    condition     = keys(aws_route_table_association.private) == ["ap-northeast-2a", "ap-northeast-2c"]
    error_message = "2a, 2c 프라이빗 서브넷이 private 라우팅 테이블 하나를 같이 쓴다"
  }

  assert {
    condition     = length(aws_route_table.db.route) == 0 && keys(aws_route_table_association.db) == ["ap-northeast-2a", "ap-northeast-2c"]
    error_message = "DB 서브넷 2a, 2c 는 기본 경로가 없는 db 라우팅 테이블을 쓴다"
  }

  assert {
    condition     = alltrue([for a in aws_route_table_association.db : a.route_table_id == aws_route_table.db.id && a.route_table_id != aws_route_table.private.id])
    error_message = "DB 서브넷은 NAT 경로가 붙는 private 라우팅 테이블에 묶이지 않는다"
  }

  assert {
    condition     = alltrue([for s in aws_subnet.public : s.tags["kubernetes.io/role/elb"] == "1"]) && aws_subnet.private["ap-northeast-2c"].tags["kubernetes.io/role/internal-elb"] == "1"
    error_message = "LB Controller 서브넷 태그"
  }

  assert {
    condition     = keys(aws_route_table_association.public) == ["ap-northeast-2a", "ap-northeast-2c"] && alltrue([for a in aws_route_table_association.public : a.route_table_id == aws_route_table.public.id])
    error_message = "퍼블릭 서브넷 2a, 2c 는 인터넷 게이트웨이로 나가는 public 라우팅 테이블을 쓴다"
  }

  assert {
    condition     = aws_vpc_security_group_ingress_rule.node_from_public.cidr_ipv4 == "10.50.200.0/24"
    error_message = "노드는 NLB 가 있는 2a 퍼블릭 서브넷에서만 받는다. 2c 는 열지 않는다"
  }

  assert {
    condition     = alltrue([for r in aws_vpc_security_group_ingress_rule.rds_from_node : r.from_port == 5432 && r.to_port == 5432 && r.ip_protocol == "tcp"])
    error_message = "RDS 는 5432 만 받는다"
  }

  assert {
    condition = (
      aws_vpc_security_group_ingress_rule.rds_from_node["service"].security_group_id == aws_security_group.rds["service"].id
      && aws_vpc_security_group_ingress_rule.rds_from_node["service"].referenced_security_group_id == aws_security_group.node_role["app"].id
      && aws_vpc_security_group_ingress_rule.rds_from_node["ops"].security_group_id == aws_security_group.rds["ops"].id
      && aws_vpc_security_group_ingress_rule.rds_from_node["ops"].referenced_security_group_id == aws_security_group.node_role["ops"].id
    )
    error_message = "service RDS 는 app 노드 역할 그룹, ops RDS 는 ops 노드 역할 그룹에서만 받는다"
  }

  assert {
    condition     = aws_security_group.node_role["app"].id != aws_security_group.node_role["ops"].id && aws_security_group.rds["service"].id != aws_security_group.rds["ops"].id
    error_message = "역할 그룹과 RDS 그룹은 서로 다른 그룹이다"
  }
}
