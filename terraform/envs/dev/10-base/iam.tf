# Pod Identity 역할은 클러스터와 따로 늘 켜 둔다. 매일 다시 만들어도 ARN 이 그대로라 정책 검토와 CloudTrail 기록이 이어진다.
# 연결(aws_eks_pod_identity_association)은 클러스터가 있어야 해서 20-eks 가 만든다.
# 정책 문서는 보안팀이 리뷰하는 iam/policies 에 둔다 (CODEOWNERS)
locals {
  policy_dir = "${path.module}/../../../../iam/policies"

  policy_vars = {
    public_bucket_arn  = aws_s3_bucket.this["public"].arn
    private_bucket_arn = aws_s3_bucket.this["private"].arn
    hosted_zone_arn    = "arn:aws:route53:::hostedzone/${var.route53_zone_id}"
    ops_dbuser_arn     = "arn:aws:rds-db:${var.region}:${var.aws_account_id}:dbuser:${module.rds["ops"].resource_id}"
    service_dbuser_arn = "arn:aws:rds-db:${var.region}:${var.aws_account_id}:dbuser:${module.rds["service"].resource_id}"
    secret_reader_arns = [for k in keys(local.service_secrets) : "arn:aws:iam::${var.aws_account_id}:role/${var.name}-secrets-${k}"]
    secret_arns = concat(
      ["arn:aws:secretsmanager:${var.region}:${var.aws_account_id}:secret:${var.name}/*"],
      [for n in ["watchnyang", "services/maemusae"] : "arn:aws:secretsmanager:${var.region}:${var.aws_account_id}:secret:${n}/*"],
      [for db in module.rds : db.master_secret_arn],
    )
  }
}

locals {
  # 서비스 => 읽을 수 있는 비밀. 이름이 maemusae/ 로 시작해도 와치냥과 플랫폼 것이 섞여 있어 하나씩 적는다
  service_secrets = {
    maemusae = ["maemusae/api", "maemusae/smtp", "maemusae/openai", "maemusae/litellm", "services/maemusae/llm-key"]
    # 매무새 가상 키는 와치냥 LiteLLM 이 아직 매무새 키를 등록하고 있어 넣는다. 매무새 LiteLLM 으로 옮기면 뺀다
    watchnyang = ["watchnyang/openai", "watchnyang/litellm", "watchnyang/ops-llm-key", "watchnyang/ops", "watchnyang/alertmanager-token", "maemusae/discord", "maemusae/github-rollback-app", "services/maemusae/llm-key"]
    platform   = ["maemusae/argocd", "maemusae/grafana", "maemusae/discord-alerts-webhook", "watchnyang/alertmanager-token"]
  }
}

# External Secrets 가 서비스마다 바꿔 쓰는 역할. SecretStore 의 provider.aws.role 에 적는다
data "aws_iam_policy_document" "secret_reader_trust" {
  statement {
    # Pod Identity 세션 태그가 다음 역할로 이어져서 TagSession 이 없으면 AssumeRole 이 거부된다
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "AWS"
      identifiers = [module.pod_identity.identities["external-secrets"].role_arn]
    }
  }
}

resource "aws_iam_role" "secret_reader" {
  for_each = local.service_secrets

  name               = "${var.name}-secrets-${each.key}"
  description        = "External Secrets reads ${each.key} secrets"
  assume_role_policy = data.aws_iam_policy_document.secret_reader_trust.json
}

resource "aws_iam_role_policy" "secret_reader" {
  for_each = local.service_secrets

  name = "secrets-read"
  role = aws_iam_role.secret_reader[each.key].id
  policy = templatefile("${local.policy_dir}/secrets-reader.json.tftpl", {
    secret_arns = concat(
      # Secrets Manager 가 ARN 끝에 무작위 6글자를 붙인다
      [for n in each.value : "arn:aws:secretsmanager:${var.region}:${var.aws_account_id}:secret:${n}-??????"],
      # 매무새 api 의 DB 접속 정보
      each.key == "maemusae" ? [module.rds["service"].master_secret_arn] : [],
    )
  })
}

module "pod_identity" {
  source = "../../../modules/pod-identity"

  name = var.name
  identities = merge(
    {
      aws-load-balancer-controller = { namespace = "kube-system", service_account = "aws-load-balancer-controller", policy_json = file("${local.policy_dir}/aws-load-balancer-controller.json") }
      external-secrets             = { namespace = "external-secrets", service_account = "external-secrets", policy_json = templatefile("${local.policy_dir}/external-secrets.json.tftpl", local.policy_vars) }
      loki                         = { namespace = "monitoring", service_account = "loki", policy_json = templatefile("${local.policy_dir}/loki.json.tftpl", local.policy_vars) }
      grafana                      = { namespace = "monitoring", service_account = "kube-prometheus-stack-grafana", policy_json = file("${local.policy_dir}/grafana-cloudwatch.json") }
      alertmanager                 = { namespace = "monitoring", service_account = "kube-prometheus-stack-alertmanager", policy_json = templatefile("${local.policy_dir}/alertmanager.json.tftpl", { heartbeat_topic_arn = "arn:aws:sns:${var.region}:${var.aws_account_id}:${aws_sns_topic.alertmanager_heartbeat.name}" }) }
      api                          = { namespace = "maemusae", service_account = "api", policy_json = templatefile("${local.policy_dir}/api.json.tftpl", local.policy_vars) }
      ebs-csi                      = { namespace = "kube-system", service_account = "ebs-csi-controller-sa", managed_policy_arns = ["arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"] }
      ops-worker                   = { namespace = "watchnyang", service_account = "ops-worker", policy_json = templatefile("${local.policy_dir}/ops-worker.json.tftpl", local.policy_vars) }
      # 승인 봇(ops-approvals)은 통합 API 만 부르고 AWS 권한이 없어 여기에 없다
      ops-api = { namespace = "watchnyang", service_account = "ops-api", policy_json = templatefile("${local.policy_dir}/ops-api.json.tftpl", local.policy_vars) }
      litellm = { namespace = "watchnyang", service_account = "litellm", policy_json = templatefile("${local.policy_dir}/litellm.json.tftpl", local.policy_vars) }
      # 매무새 LiteLLM. RDS service 의 litellm DB 만 쓴다
      service-litellm = { namespace = "maemusae", service_account = "litellm", policy_json = templatefile("${local.policy_dir}/service-litellm.json.tftpl", local.policy_vars) }
      ops-migrate     = { namespace = "watchnyang", service_account = "ops-migrate", policy_json = templatefile("${local.policy_dir}/ops-migrate.json.tftpl", local.policy_vars) }
    },
    var.route53_zone_id == "" ? {} : {
      external-dns = { namespace = "external-dns", service_account = "external-dns", policy_json = templatefile("${local.policy_dir}/external-dns.json.tftpl", local.policy_vars) }
    },
  )
}

# bootstrap 이 만든 공급자를 읽는다
data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

locals {
  ecr_pushers = toset(values(var.ecr_repositories))
}

data "aws_iam_policy_document" "ecr_push_trust" {
  for_each = local.ecr_pushers

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.github_oidc_repositories[each.key]}:ref:${var.ecr_push_ref}"]
    }
  }
}

resource "aws_iam_role" "ecr_push" {
  for_each = local.ecr_pushers

  name               = "${var.name}-gha-ecr-${lower(split("/", each.key)[1])}"
  description        = "GitHub Actions ECR push from ${each.key}"
  assume_role_policy = data.aws_iam_policy_document.ecr_push_trust[each.key].json
}

resource "aws_iam_role_policy" "ecr_push" {
  for_each = local.ecr_pushers

  name = "ecr-push"
  role = aws_iam_role.ecr_push[each.key].id
  policy = templatefile("${local.policy_dir}/github-ecr-push.json.tftpl", {
    repository_arns = [for name, repo in var.ecr_repositories : aws_ecr_repository.this[name].arn if repo == each.key]
  })
}

# 스캔은 PR 에서도 돌아서 main 만 믿는 ECR push 역할과 따로 둔다. 합치면 PR 이 이미지를 push 할 수 있게 된다
data "aws_iam_policy_document" "scan_upload_trust" {
  for_each = toset(var.security_scan_repositories)

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.github_oidc_repositories[each.key]}:ref:refs/heads/main", "repo:${var.github_oidc_repositories[each.key]}:pull_request"]
    }
  }
}

resource "aws_iam_role" "scan_upload" {
  for_each = toset(var.security_scan_repositories)

  name               = "${var.name}-gha-scan-${lower(split("/", each.key)[1])}"
  description        = "GitHub Actions security scan upload from ${each.key}"
  assume_role_policy = data.aws_iam_policy_document.scan_upload_trust[each.key].json
}

resource "aws_iam_role_policy" "scan_upload" {
  for_each = toset(var.security_scan_repositories)

  name = "security-scan-upload"
  role = aws_iam_role.scan_upload[each.key].id
  policy = templatefile("${local.policy_dir}/github-security-scan-upload.json.tftpl", {
    private_bucket_arn = aws_s3_bucket.this["private"].arn
    repo               = split("/", each.key)[1]
  })
}
