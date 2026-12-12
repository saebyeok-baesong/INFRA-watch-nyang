resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = var.name }
}

resource "aws_default_security_group" "this" {
  vpc_id = aws_vpc.this.id
}

resource "aws_subnet" "public" {
  for_each = var.public_subnets

  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  cidr_block        = each.value

  # AWS Load Balancer Controller 가 이 태그로 인터넷용 로드밸런서를 둘 서브넷을 찾는다
  tags = {
    Name                     = "${var.name}-public-${each.key}"
    "kubernetes.io/role/elb" = "1"
  }
}

resource "aws_subnet" "private" {
  for_each = var.private_subnets

  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  cidr_block        = each.value

  tags = {
    Name                              = "${var.name}-private-${each.key}"
    "kubernetes.io/role/internal-elb" = "1"
  }
}

# DB 전용 서브넷. 노드 서브넷과 라우팅 테이블을 나눠 20-eks 의 NAT 경로가 닿지 않는다
resource "aws_subnet" "db" {
  for_each = var.db_subnets

  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  cidr_block        = each.value

  tags = { Name = "${var.name}-db-${each.key}" }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = { Name = var.name }
}

# NAT Gateway 는 20-eks 가 코어타임에만 만든다. EIP 만 늘 남겨 외부 API 에 알려 줄 출구 IP 를 고정한다
resource "aws_eip" "nat" {
  domain = "vpc"

  tags = { Name = "${var.name}-nat" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }

  tags = { Name = "${var.name}-public" }
}

resource "aws_route_table_association" "public" {
  for_each = aws_subnet.public

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

# 기본 경로(0.0.0.0/0 -> NAT)는 20-eks 가 NAT 와 함께 더하고 지운다
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.this.id

  tags = { Name = "${var.name}-private" }
}

resource "aws_route_table_association" "private" {
  for_each = aws_subnet.private

  subnet_id      = each.value.id
  route_table_id = aws_route_table.private.id
}

# VPC 안 local 경로만 있다. 기본 경로를 더하지 않는다
resource "aws_route_table" "db" {
  vpc_id = aws_vpc.this.id

  tags = { Name = "${var.name}-db" }
}

resource "aws_route_table_association" "db" {
  for_each = aws_subnet.db

  subnet_id      = each.value.id
  route_table_id = aws_route_table.db.id
}

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id]

  tags = { Name = "${var.name}-s3" }
}

# EKS 노드 보안 그룹. 클러스터는 매일 새로 만들지만 RDS 가 이 그룹 ID 를 참조해야 해서 늘 켜 두는 층에 둔다.
# kubernetes.io/cluster 태그를 달지 않는다. LB Controller 는 그 태그가 붙은 EKS 클러스터 보안 그룹에 NLB 규칙을 넣는다.
resource "aws_security_group" "node" {
  name        = "${var.name}-eks-node"
  description = "EKS nodes. Attached to every node group by the 20-eks layer"
  vpc_id      = aws_vpc.this.id

  tags = { Name = "${var.name}-eks-node" }
}

resource "aws_vpc_security_group_ingress_rule" "node_self" {
  security_group_id            = aws_security_group.node.id
  referenced_security_group_id = aws_security_group.node.id
  ip_protocol                  = "-1"
  description                  = "node to node"
}

resource "aws_vpc_security_group_ingress_rule" "node_from_public" {
  security_group_id = aws_security_group.node.id
  cidr_ipv4         = var.public_subnets[var.nlb_availability_zone]
  ip_protocol       = "tcp"
  from_port         = 0
  to_port           = 65535
  description       = "NLB health checks from the public subnet"
}

resource "aws_vpc_security_group_egress_rule" "node_all" {
  security_group_id = aws_security_group.node.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# 노드그룹 역할별 보안 그룹. 규칙은 없고 RDS 보안 그룹이 출발지로만 참조한다.
# 모든 노드가 같이 쓰는 node 그룹에 더해 20-eks 가 해당 노드그룹 시작 템플릿에 붙인다
resource "aws_security_group" "node_role" {
  for_each = toset(values(var.rds_access))

  name        = "${var.name}-eks-node-${each.key}"
  description = "EKS ${each.key} nodes. Source for the RDS that this role may reach"
  vpc_id      = aws_vpc.this.id

  tags = { Name = "${var.name}-eks-node-${each.key}" }
}

# RDS 마다 보안 그룹을 따로 둔다. service 는 app 노드, ops 는 ops 노드에서만 들어온다.
# 서비스 쪽이 뚫려도 ops DB(장애 이력, 보안 점검 결과, LiteLLM 키)로 가는 네트워크 경로가 없다
resource "aws_security_group" "rds" {
  for_each = var.rds_access

  name        = "${var.name}-rds-${each.key}"
  description = "PostgreSQL ${each.key} from ${each.value} nodes only"
  vpc_id      = aws_vpc.this.id

  tags = { Name = "${var.name}-rds-${each.key}" }

  # 이름이 바뀌어 새로 만들 때 RDS 에서 떼기 전에 지우려다 막히지 않게 한다
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "rds_from_node" {
  for_each = var.rds_access

  security_group_id            = aws_security_group.rds[each.key].id
  referenced_security_group_id = aws_security_group.node_role[each.value].id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  description                  = "PostgreSQL from ${each.value} nodes"
}

# 하나였던 퍼블릭 서브넷은 2a 것이 된다. 새로 만들지 않고 state 주소만 옮긴다
moved {
  from = aws_subnet.public
  to   = aws_subnet.public["ap-northeast-2a"]
}

moved {
  from = aws_route_table_association.public
  to   = aws_route_table_association.public["ap-northeast-2a"]
}

# 하나였던 RDS 보안 그룹은 service 것이 된다. 이름이 바뀌어 새로 만들고(create_before_destroy) RDS 에 붙인 뒤 옛 그룹을 지운다
moved {
  from = aws_security_group.rds
  to   = aws_security_group.rds["service"]
}

moved {
  from = aws_vpc_security_group_ingress_rule.rds_from_node
  to   = aws_vpc_security_group_ingress_rule.rds_from_node["service"]
}
