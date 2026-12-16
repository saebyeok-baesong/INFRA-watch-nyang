# AWS 에 접속하지 않는 plan. 10-base 의 output 을 아래 값으로 흉내 낸다. terraform init -backend=false && terraform test
mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012", arn = "arn:aws:iam::123456789012:user/tester" }
  }
  mock_data "aws_iam_session_context" {
    defaults = { issuer_arn = "arn:aws:iam::123456789012:user/tester" }
  }
}

override_data {
  target = data.terraform_remote_state.base
  values = {
    outputs = {
      name                         = "maemusae"
      private_subnet_ids_by_az     = { "ap-northeast-2a" = "subnet-priv-a", "ap-northeast-2c" = "subnet-priv-c" }
      node_security_group_id       = "sg-node"
      node_role_security_group_ids = { app = "sg-node-app", ops = "sg-node-ops" }
      public_subnet_ids_by_az      = { "ap-northeast-2a" = "subnet-pub-a", "ap-northeast-2c" = "subnet-pub-c" }
      private_route_table_id       = "rtb-priv"
      nat_eip_allocation_id        = "eipalloc-0123"
      pod_identities = {
        loki    = { namespace = "monitoring", service_account = "loki", role_arn = "arn:aws:iam::123456789012:role/maemusae-loki" }
        ebs-csi = { namespace = "kube-system", service_account = "ebs-csi-controller-sa", role_arn = "arn:aws:iam::123456789012:role/maemusae-ebs-csi" }
      }
    }
  }
}

variables {
  aws_account_id       = "123456789012"
  caller_cidr          = "203.0.113.10/32"
  admin_principal_arns = ["arn:aws:iam::123456789012:user/tester", "arn:aws:iam::123456789012:role/maemusae-gha-apply"]
  rbac_groups          = { "arn:aws:iam::123456789012:user/fullstack" = ["watchnyang-port-forward"] }
}

run "default" {
  command = plan

  # 노드그룹 서브넷이 NAT 경로 ID 를 거쳐 오므로 plan 에서 알 수 있게 한다
  override_resource {
    target          = aws_route.private_nat
    override_during = plan
    values          = { id = "r-rtb-priv1080289494" }
  }

  assert {
    condition     = aws_nat_gateway.this.subnet_id == "subnet-pub-c" && aws_nat_gateway.this.allocation_id == "eipalloc-0123"
    error_message = "NAT 는 와치냥과 같은 퍼블릭 2c 에 10-base 의 EIP 로 만든다"
  }

  assert {
    condition     = aws_route.private_nat.route_table_id == "rtb-priv" && aws_route.private_nat.destination_cidr_block == "0.0.0.0/0"
    error_message = "10-base 의 private 라우팅 테이블에 NAT 기본 경로를 더한다"
  }

  assert {
    condition = (
      module.eks.node_role_security_group_ids["app"] == "sg-node-app"
      && module.eks.node_role_security_group_ids["ops"] == "sg-node-ops"
      && module.eks.node_role_security_group_ids["platform"] == null
    )
    error_message = "RDS 로 가는 역할 보안 그룹은 app, ops 노드에만 하나씩 붙고 platform 에는 붙지 않는다"
  }

  assert {
    condition     = var.node_groups["platform"].az == "ap-northeast-2c"
    error_message = "platform 노드는 10-base 의 Prometheus 볼륨과 같은 2c 에 둔다. 한쪽을 바꾸면 10-base 테스트의 같은 값도 바꾼다"
  }

  assert {
    condition     = module.eks.node_groups["app"].subnet_ids == toset(["subnet-priv-a"]) && module.eks.node_groups["platform"].subnet_ids == toset(["subnet-priv-c"])
    error_message = "app 은 2a, platform 은 2c"
  }

  assert {
    condition     = module.eks.node_groups["app"].labels["role"] == "app" && one(module.eks.node_groups["platform"].taints) == "role=platform:NO_SCHEDULE"
    error_message = "노드그룹 이름이 라벨과 taint role=<이름> 이 된다"
  }

  assert {
    condition     = module.eks.node_groups["ops"].subnet_ids == toset(["subnet-priv-c"]) && one(module.eks.node_groups["ops"].taints) == "role=ops:NO_SCHEDULE"
    error_message = "와치냥 ops 노드는 매무새(2a)와 다른 2c 에 두고 role=ops taint 로 다른 Pod 를 막는다"
  }

  assert {
    condition     = module.eks.addons == tolist(["aws-ebs-csi-driver", "coredns", "eks-pod-identity-agent", "kube-proxy", "metrics-server", "vpc-cni"])
    error_message = "EKS 애드온 6개. metrics-server 는 매무새 HPA 가 쓴다"
  }

  assert {
    condition     = module.eks.rbac_groups == { "arn:aws:iam::123456789012:user/fullstack" = toset(["watchnyang-port-forward"]) }
    error_message = "팀원은 EKS 정책 없이 쿠버네티스 그룹만 받는다. 권한은 gitops 의 RoleBinding 이 정한다"
  }

  assert {
    condition     = keys(aws_eks_pod_identity_association.this) == ["ebs-csi", "loki"]
    error_message = "10-base 의 Pod Identity 표마다 연결"
  }
}
