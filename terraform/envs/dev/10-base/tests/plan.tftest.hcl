# AWS 에 접속하지 않는 plan. terraform init -backend=false && terraform test
mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

variables {
  aws_account_id = "123456789012"
  alert_email    = "ops@example.com"
  # 기본값은 실제 도메인이다. with_domain 만 도메인을 넣는다
  route53_zone_id = ""
  ses_domain      = ""
}

run "no_domain" {
  command = plan

  assert {
    condition     = keys(module.rds) == ["ops", "service"]
    error_message = "service 와 ops DB 2개. watchnyang, litellm 은 ops 안의 DB 다"
  }

  assert {
    condition     = alltrue([for db in module.rds : length(db.alarm_names) == 3])
    error_message = "DB 마다 CPU, 저장 공간, 연결 경보"
  }

  assert {
    condition     = keys(aws_ecr_repository.this) == ["api", "guardrail", "ops", "ops-web", "ops-web-api", "web"]
    error_message = "ECR 저장소는 매무새의 web, api, OPS 이미지 하나(ops), 와치냥 Web(ops-web, ops-web-api), 가드레일(guardrail)"
  }

  assert {
    condition     = keys(aws_ecr_lifecycle_policy.this) == keys(aws_ecr_repository.this)
    error_message = "ECR 저장소마다 수명 주기 정책"
  }

  assert {
    condition     = { for k, p in aws_ecr_lifecycle_policy.this : k => jsondecode(p.policy).rules[0].selection.countNumber } == { api = 30, guardrail = 5, ops = 30, ops-web = 30, ops-web-api = 30, web = 30 }
    error_message = "가드레일만 이미지 5개, 나머지는 30개를 남긴다"
  }

  assert {
    condition     = keys(aws_iam_role.ecr_push) == ["saebyeok-baesong/OPS-watch-nyang", "saebyeok-baesong/SECURITY-watch-nyang", "saebyeok-baesong/SERVICE-maemusae", "saebyeok-baesong/SERVICE-watch-nyang"]
    error_message = "ECR push 역할은 GitHub 저장소마다 하나"
  }

  assert {
    condition     = keys(module.pod_identity.identities) == ["alertmanager", "api", "aws-load-balancer-controller", "ebs-csi", "external-secrets", "grafana", "litellm", "loki", "ops-api", "ops-migrate", "ops-worker", "service-litellm"]
    error_message = "Route53 영역이 없으면 ExternalDNS 역할을 만들지 않는다"
  }

  assert {
    condition     = length(aws_sesv2_email_identity.report) == 0 && length(aws_route53_record.ses_dkim) == 0 && length(aws_acm_certificate.this) == 0
    error_message = "ses_domain 이 비면 SES 와 인증서를 만들지 않는다"
  }

  assert {
    condition     = length(aws_lambda_function.coretime_probe) == 0 && length(aws_scheduler_schedule.coretime_probe) == 0 && length(aws_cloudwatch_metric_alarm.coretime_probe) == 0
    error_message = "ses_domain 이 비면 열어 볼 주소가 없어 코어타임 점검을 만들지 않는다"
  }

  assert {
    condition     = aws_s3_bucket.this["public"].bucket == "maemusae-public-123456789012" && aws_s3_bucket.this["private"].bucket == "maemusae-private-123456789012" && alltrue([for b in aws_s3_bucket.this : !b.force_destroy])
    error_message = "버킷은 public, private 2개이고 객체가 있으면 지우지 않는다"
  }

  assert {
    condition     = keys(aws_s3_bucket_server_side_encryption_configuration.this) == ["private", "public"] && keys(aws_s3_bucket_public_access_block.this) == keys(aws_s3_bucket.this)
    error_message = "모든 버킷에 SSE 와 퍼블릭 차단 설정"
  }

  assert {
    condition = (
      aws_s3_bucket_public_access_block.this["private"].block_public_policy && aws_s3_bucket_public_access_block.this["private"].restrict_public_buckets &&
      !aws_s3_bucket_public_access_block.this["public"].block_public_policy && !aws_s3_bucket_public_access_block.this["public"].restrict_public_buckets &&
      alltrue([for b in aws_s3_bucket_public_access_block.this : b.block_public_acls && b.ignore_public_acls])
    )
    error_message = "public 만 버킷 정책으로 공개하고 ACL 공개는 둘 다 막는다"
  }

  assert {
    condition = {
      for r in aws_s3_bucket_lifecycle_configuration.private.rule : r.id => [one(r.filter).prefix, try(one(r.expiration).days, null)] if length(r.expiration) > 0
      } == {
      expire-cloudtrail     = ["cloudtrail/", 365]
      expire-loki           = ["loki/", 14]
      expire-security-scans = ["security-scans/", 90]
    }
    error_message = "private 은 접두사마다 만료 규칙이 있고 mms/ 는 지우지 않는다"
  }

  assert {
    condition     = aws_cloudtrail.this.s3_key_prefix == "cloudtrail" && output.security_scan_prefix == "security-scans/"
    error_message = "CloudTrail 과 스캔 결과는 private 버킷의 접두사 아래에 쌓인다"
  }

  assert {
    condition     = alltrue([for k in ["ops-api", "ops-worker", "ops-migrate"] : module.pod_identity.identities[k].namespace == "watchnyang" && module.pod_identity.identities[k].service_account == k])
    error_message = "OPS 프로그램마다 watchnyang 의 자기 서비스 계정을 쓴다"
  }

  assert {
    condition     = keys(aws_iam_role.scan_upload) == ["saebyeok-baesong/INFRA-watch-nyang", "saebyeok-baesong/OPS-watch-nyang", "saebyeok-baesong/SERVICE-maemusae"]
    error_message = "스캔 업로드 역할은 SERVICE, OPS, INFRA 마다 하나"
  }

  assert {
    condition     = aws_secretsmanager_secret.app["openai"].name == "maemusae/openai" && aws_secretsmanager_secret.app["github-rollback-app"].name == "maemusae/github-rollback-app"
    error_message = "앱 비밀과 롤백 App 키는 External Secrets 가 읽는 maemusae/ 아래에 만든다"
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.alertmanager_heartbeat.treat_missing_data == "breaching" && !aws_cloudwatch_metric_alarm.alertmanager_heartbeat.actions_enabled
    error_message = "생존 신호가 없으면 울리고, 알림은 클러스터를 올린 뒤 eks.sh 가 켠다"
  }

  assert {
    condition     = aws_sns_topic_subscription.alerts_email.protocol == "email" && aws_sns_topic_subscription.alerts_discord.protocol == "lambda"
    error_message = "alerts 주제는 메일과 Discord Lambda 로 함께 보낸다"
  }

  assert {
    condition     = aws_lambda_function.discord_alerts.runtime == "python3.13" && aws_lambda_function.discord_alerts.architectures == tolist(["arm64"]) && aws_cloudwatch_log_group.discord_alerts.retention_in_days == 14
    error_message = "Discord Lambda 는 python3.13 arm64, 로그는 14일"
  }
}

# subnet id, ARN 은 apply 뒤에 정해져서 plan 에서 비교하려면 값을 정해 둔다
run "rds_wiring" {
  command = plan

  override_resource {
    target          = module.network.aws_subnet.db["ap-northeast-2a"]
    override_during = plan
    values          = { id = "subnet-db-2a" }
  }

  override_resource {
    target          = module.network.aws_subnet.db["ap-northeast-2c"]
    override_during = plan
    values          = { id = "subnet-db-2c" }
  }

  override_resource {
    target          = module.network.aws_subnet.private["ap-northeast-2a"]
    override_during = plan
    values          = { id = "subnet-node-2a" }
  }

  override_resource {
    target          = module.network.aws_subnet.private["ap-northeast-2c"]
    override_during = plan
    values          = { id = "subnet-node-2c" }
  }

  override_resource {
    target          = module.rds["service"].aws_db_instance.this
    override_during = plan
    values          = { arn = "arn:aws:rds:ap-northeast-2:123456789012:db:maemusae-service", master_user_secret = [{ secret_arn = "arn:aws:secretsmanager:ap-northeast-2:123456789012:secret:rds!maemusae-service" }] }
  }

  override_resource {
    target          = module.rds["ops"].aws_db_instance.this
    override_during = plan
    values          = { arn = "arn:aws:rds:ap-northeast-2:123456789012:db:watchnyang-ops", resource_id = "db-OPS", master_user_secret = [{ secret_arn = "arn:aws:secretsmanager:ap-northeast-2:123456789012:secret:rds!watchnyang-ops" }] }
  }

  override_resource {
    target          = aws_sns_topic.alerts
    override_during = plan
    values          = { arn = "arn:aws:sns:ap-northeast-2:123456789012:maemusae-alerts" }
  }

  assert {
    condition     = toset(aws_db_subnet_group.this.subnet_ids) == toset(["subnet-db-2a", "subnet-db-2c"])
    error_message = "RDS 서브넷 그룹에는 DB 서브넷 2a, 2c 만 들어간다"
  }

  assert {
    condition     = module.rds["service"].availability_zone == "ap-northeast-2a" && module.rds["ops"].availability_zone == "ap-northeast-2c"
    error_message = "RDS 는 쓰는 노드와 같은 AZ 에 둔다. service 는 2a, ops 는 2c 다. 바꾸려면 AWS 에서 먼저 옮긴다(docs/runbooks/rds-az-move.md)"
  }

  assert {
    condition     = keys(module.network.rds_security_group_ids) == ["ops", "service"] && keys(module.network.node_role_security_group_ids) == ["app", "ops"]
    error_message = "RDS 마다 보안 그룹을 따로 두고, 접속은 service 는 app 노드, ops 는 ops 노드 역할 그룹에서만 연다"
  }

  assert {
    condition     = aws_db_event_subscription.rds.source_type == "db-instance" && aws_db_event_subscription.rds.source_ids == toset(["watchnyang-ops", "maemusae-service"])
    error_message = "RDS 이벤트 구독은 DB 2개를 모두 받는다"
  }

  assert {
    condition     = aws_db_event_subscription.rds.sns_topic == "arn:aws:sns:ap-northeast-2:123456789012:maemusae-alerts"
    error_message = "RDS 이벤트는 CloudWatch 경보와 같은 alerts 주제로 간다"
  }

  assert {
    condition     = local.policy_vars.ops_dbuser_arn == "arn:aws:rds-db:ap-northeast-2:123456789012:dbuser:db-OPS"
    error_message = "rds-db:connect 는 ops 인스턴스의 리소스 ID 로 dbuser 를 가리킨다"
  }
}

run "prometheus_volume" {
  command = plan

  assert {
    condition     = aws_ebs_volume.prometheus.availability_zone == "ap-northeast-2c"
    error_message = "Prometheus 볼륨은 20-eks 의 platform 노드그룹과 같은 2c 에 둔다. 한쪽을 바꾸면 20-eks 테스트의 같은 값도 바꾼다"
  }

  assert {
    condition     = aws_ebs_volume.prometheus.encrypted && aws_ebs_volume.prometheus.type == "gp3" && aws_ebs_volume.prometheus.final_snapshot
    error_message = "Prometheus 볼륨은 암호화한 gp3 이고 지울 때 마지막 스냅샷을 남긴다"
  }

  assert {
    condition     = !contains(keys(aws_ebs_volume.prometheus.tags), "ebs.csi.aws.com/cluster")
    error_message = "EBS CSI 가 지울 수 있는 태그를 달지 않는다"
  }
}

run "private_prefixes" {
  command = plan

  override_resource {
    target          = aws_s3_bucket.this["private"]
    override_during = plan
    values          = { arn = "arn:aws:s3:::maemusae-private-123456789012" }
  }

  override_resource {
    target          = aws_s3_bucket.this["public"]
    override_during = plan
    values          = { arn = "arn:aws:s3:::maemusae-public-123456789012" }
  }

  # 정책 템플릿 변수에 RDS 리소스 ID 와 마스터 비밀 ARN 도 들어간다
  override_resource {
    target          = module.rds["ops"].aws_db_instance.this
    override_during = plan
    values          = { resource_id = "db-OPS", master_user_secret = [{ secret_arn = "arn:aws:secretsmanager:ap-northeast-2:123456789012:secret:rds!watchnyang-ops" }] }
  }

  override_resource {
    target          = module.rds["service"].aws_db_instance.this
    override_during = plan
    values          = { resource_id = "db-SERVICE", master_user_secret = [{ secret_arn = "arn:aws:secretsmanager:ap-northeast-2:123456789012:secret:rds!maemusae-service" }] }
  }

  assert {
    condition = (
      length(regexall(":secret:watchnyang/", aws_iam_role_policy.secret_reader["maemusae"].policy)) == 1 &&
      strcontains(aws_iam_role_policy.secret_reader["maemusae"].policy, ":secret:watchnyang/maemusae-ingest-token-??????") &&
      !anytrue([for n in ["maemusae/api", "maemusae/smtp", "maemusae/openai", "maemusae/litellm", "services/", "rds!"] : strcontains(aws_iam_role_policy.secret_reader["watchnyang"].policy, ":secret:${n}")]) &&
      !anytrue([for k in ["maemusae", "watchnyang", "platform"] : strcontains(aws_iam_role_policy.secret_reader[k].policy, "/*")])
    )
    error_message = "매무새 역할은 통합 API 로 보내는 토큰 말고는 와치냥 비밀을, 와치냥 역할은 매무새 비밀과 DB 비밀번호를 읽지 못한다"
  }

  assert {
    condition     = [for n in local.service_secrets.platform : n if startswith(n, "watchnyang/")] == ["watchnyang/alertmanager-token"]
    error_message = "관측 스택은 와치냥 비밀 중 Alertmanager 가 보내는 토큰만 읽는다"
  }

  assert {
    condition     = toset(flatten(values(local.service_secrets))) == toset(concat([for s in aws_secretsmanager_secret.app : s.name], [for s in aws_secretsmanager_secret.llm : s.name], [for s in aws_secretsmanager_secret.ops : s.name]))
    error_message = "비밀을 더하면 어느 서비스가 읽는지 local.service_secrets 에도 적는다"
  }

  assert {
    condition = (
      !strcontains(module.pod_identity.policies["external-secrets"], "secretsmanager:") &&
      flatten([for st in jsondecode(module.pod_identity.policies["external-secrets"]).Statement : st.Resource]) == [for r in aws_iam_role.secret_reader : "arn:aws:iam::123456789012:role/${r.name}"]
    )
    error_message = "External Secrets 는 비밀을 직접 읽지 못하고, 서비스별 비밀 읽기 역할로만 바꿔 쓸 수 있다"
  }

  # 정책 파일이 아니라 역할에 붙는 정책을 본다. 프로그램이 다른 계정으로 접속할 수 있게 되면 여기서 걸린다
  assert {
    condition = jsonencode({
      for k, p in module.pod_identity.policies : k => flatten([
        for st in jsondecode(p).Statement : [for r in flatten([st.Resource]) : trimprefix(r, "arn:aws:rds-db:ap-northeast-2:123456789012:dbuser:")] if contains(flatten([st.Action]), "rds-db:connect")
      ]) if strcontains(p, "rds-db:connect")
      }) == jsonencode({
      litellm         = ["db-OPS/litellm_app"]
      ops-api         = ["db-OPS/ingest_app"]
      ops-migrate     = ["db-OPS/watchnyang_owner"]
      ops-worker      = ["db-OPS/worker_app"]
      service-litellm = ["db-SERVICE/litellm_app"]
    })
    error_message = "DB 계정은 프로그램마다 하나다. 쓰기 계정 ingest_app 은 ops-api 만 쓰고, 승인 봇은 DB 에 접속하지 못한다"
  }

  assert {
    condition = alltrue([
      for repo, p in aws_iam_role_policy.scan_upload : jsondecode(p.policy).Statement == [{
        Effect   = "Allow"
        Action   = ["s3:PutObject"]
        Resource = "arn:aws:s3:::maemusae-private-123456789012/security-scans/${split("/", repo)[1]}/*"
      }]
    ])
    error_message = "저장소마다 자기 security-scans/<저장소 이름>/ 아래에만 PutObject"
  }

  assert {
    condition     = jsondecode(templatefile("${local.policy_dir}/api.json.tftpl", local.policy_vars)).Statement[2].Resource == ["arn:aws:s3:::maemusae-public-123456789012/*", "arn:aws:s3:::maemusae-private-123456789012/mms/*"]
    error_message = "api 는 public 전체와 private mms/ 를 읽고 쓴다"
  }

  assert {
    condition = alltrue([
      for f, prefix in { "api.json.tftpl" = "mms/*", "loki.json.tftpl" = "loki/*", "ops-worker.json.tftpl" = "security-scans/*" } :
      contains([for st in jsondecode(templatefile("${local.policy_dir}/${f}", local.policy_vars)).Statement : try(st.Condition.StringLike["s3:prefix"], null) if st.Resource == "arn:aws:s3:::maemusae-private-123456789012"], [prefix])
    ])
    error_message = "private 버킷 목록은 자기 접두사로만 볼 수 있다"
  }

  assert {
    condition     = alltrue([for st in jsondecode(file("${local.policy_dir}/grafana-cloudwatch.json")).Statement : st.Effect == "Allow" && alltrue([for a in st.Action : can(regex("^cloudwatch:(Get|List|Describe)", a))])])
    error_message = "Grafana 는 CloudWatch 지표와 알람을 읽기만 한다"
  }

  assert {
    condition     = jsondecode(templatefile("${local.policy_dir}/loki.json.tftpl", local.policy_vars)).Statement[1].Resource == "arn:aws:s3:::maemusae-private-123456789012/loki/*" && jsondecode(templatefile("${local.policy_dir}/ops-worker.json.tftpl", local.policy_vars)).Statement[1].Resource == "arn:aws:s3:::maemusae-private-123456789012/security-scans/*"
    error_message = "loki 는 loki/, worker 는 security-scans/ 객체만"
  }
}

run "with_domain" {
  command = plan

  # 실제 DKIM 토큰은 apply 뒤에 알 수 있다
  override_resource {
    target          = aws_sesv2_email_identity.report[0]
    override_during = plan
    values = {
      dkim_signing_attributes = { tokens = ["t1", "t2", "t3"] }
    }
  }

  variables {
    route53_zone_id = "Z0000000000000"
    ses_domain      = "example.com"
  }

  assert {
    condition     = contains(keys(module.pod_identity.identities), "external-dns")
    error_message = "Route53 영역이 있으면 ExternalDNS 역할을 만든다"
  }

  assert {
    condition     = length(aws_sesv2_email_identity.report) == 1 && length(aws_route53_record.ses_dkim) == 3
    error_message = "ses_domain 과 영역이 있으면 SES 도메인, DKIM 레코드 3개"
  }

  assert {
    condition     = [for c in aws_acm_certificate.this : c.domain_name] == ["example.com", "maemusae.example.com", "ops-api.example.com"] && length(aws_acm_certificate_validation.this) == 3
    error_message = "와치냥, 매무새, ops-api 도메인마다 인증서를 따로 만든다"
  }

  assert {
    condition     = jsondecode(aws_lambda_function.coretime_probe[0].environment[0].variables.URLS) == ["https://maemusae.example.com/", "https://maemusae.example.com/api/auth/terms"]
    error_message = "코어타임 점검은 web(/)과 api+DB(/api/auth/terms)를 연다"
  }

  assert {
    condition     = aws_scheduler_schedule.coretime_probe[0].schedule_expression_timezone == "Asia/Seoul" && aws_lambda_function.coretime_probe[0].environment[0].variables.WINDOW_START == "14:10" && aws_lambda_function.coretime_probe[0].environment[0].variables.WINDOW_END == "17:25"
    error_message = "점검은 KST 평일 14:10 부터 17:25 전까지"
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.coretime_probe[0].treat_missing_data == "notBreaching" &&
      aws_cloudwatch_metric_alarm.coretime_probe[0].evaluation_periods == 2 &&
      length(aws_cloudwatch_metric_alarm.coretime_probe[0].alarm_actions) == 1 &&
      length(aws_cloudwatch_metric_alarm.coretime_probe[0].ok_actions) == 1
    )
    error_message = "점검 경보는 10분 연속 실패에만 울리고, 코어타임 밖 빈 지표는 정상으로 보며, 울림과 회복을 alerts 주제로 보낸다"
  }
}

run "trim_lists" {
  command = plan

  variables {
    ecr_repositories = { web = "saebyeok-baesong/SERVICE-maemusae", ops = "saebyeok-baesong/OPS-watch-nyang" }
  }

  assert {
    condition     = keys(aws_ecr_repository.this) == ["ops", "web"]
    error_message = "변수 목록에서 줄을 지우면 저장소가 빠진다"
  }
}

run "ops_db_required" {
  command = plan

  variables {
    databases = { service = { node_group = "app" } }
  }

  expect_failures = [var.databases]
}

run "service_db_required" {
  command = plan

  variables {
    databases = { ops = { node_group = "ops" } }
  }

  expect_failures = [var.databases]
}

run "rds_connections_below_max" {
  command = plan

  variables {
    rds_alarm_thresholds = { cpu_percent = 80, free_storage_gib = 2, connections = 80 }
  }

  expect_failures = [var.rds_alarm_thresholds]
}

run "rds_az_must_be_db_subnet" {
  command = plan

  variables {
    databases = { service = { node_group = "app" }, ops = { node_group = "ops", availability_zone = "ap-northeast-2b" } }
  }

  expect_failures = [var.databases]
}

run "waf_counts_only" {
  command = plan

  variables {
    ses_domain = "watchnyang.click"
  }

  override_resource {
    target          = aws_wafv2_ip_set.ops_api
    override_during = plan
    values = {
      arn = "arn:aws:wafv2:ap-northeast-2:123456789012:regional/ipset/watchnyang-ops-api/x"
    }
  }

  override_resource {
    target          = aws_wafv2_ip_set.web
    override_during = plan
    values = {
      arn = "arn:aws:wafv2:ap-northeast-2:123456789012:regional/ipset/watchnyang-web/x"
    }
  }

  override_resource {
    target          = aws_wafv2_web_acl.alb
    override_during = plan
    values = {
      arn = "arn:aws:wafv2:ap-northeast-2:123456789012:regional/webacl/watchnyang-edge/x"
    }
  }

  assert {
    condition     = aws_wafv2_web_acl.alb.name == "watchnyang-edge" && aws_wafv2_web_acl.alb.visibility_config[0].metric_name == "watchnyang-edge"
    error_message = "입구 ALB 의 ACL 은 watchnyang-edge 하나다"
  }

  assert {
    condition     = output.waf_web_acl_arn == "arn:aws:wafv2:ap-northeast-2:123456789012:regional/webacl/watchnyang-edge/x"
    error_message = "Ingress 에 적을 ARN 은 watchnyang-edge 다"
  }

  assert {
    condition = alltrue([
      for r in aws_wafv2_web_acl.alb.rule :
      length(r.statement[0].managed_rule_group_statement) == 1 ? length(r.override_action[0].count) == 1 : length(r.action[0].count) == 1
      if !startswith(r.name, "ops-api-") && r.name != "web-unregistered-ip"
    ])
    error_message = "로그로 정상 요청이 걸리는지 확인하기 전에는 WAF 가 매무새 요청을 막지 않는다"
  }

  assert {
    condition     = length(aws_wafv2_web_acl.alb.default_action[0].allow) == 1 && length(aws_wafv2_web_acl.alb.rule) == 7
    error_message = "ops-api 차단 규칙 2개, 와치냥 Web 차단 규칙 1개, 관리형 규칙 그룹 3개, IP 별 요청 수 규칙 1개. 걸리지 않은 요청은 통과한다"
  }

  assert {
    condition = alltrue([
      for r in aws_wafv2_web_acl.alb.rule :
      length(r.action[0].block) == 1 && r.priority < 10
      if startswith(r.name, "ops-api-") || r.name == "web-unregistered-ip"
    ])
    error_message = "ops-api 와 와치냥 Web 규칙은 막고, 기록만 하는 규칙보다 먼저 본다"
  }

  assert {
    condition     = var.ses_domain == "watchnyang.click" && !startswith("maemusae.${var.ses_domain}", var.ses_domain)
    error_message = "와치냥 Web 규칙의 Host 는 앞부분만 비교하므로 매무새 주소와 겹치면 안 된다"
  }

  assert {
    condition = (
      toset(flatten([for f in aws_wafv2_web_acl_logging_configuration.alb.redacted_fields : f.single_header[*].name])) == toset(["authorization", "cookie", "referer"]) &&
      length(flatten([for f in aws_wafv2_web_acl_logging_configuration.alb.redacted_fields : f.query_string])) == 1
    )
    error_message = "WAF 로그에 토큰, 쿠키, 쿼리를 남기지 않는다"
  }

  assert {
    condition     = aws_cloudwatch_log_group.waf.name == "aws-waf-logs-watchnyang-edge" && aws_cloudwatch_log_group.waf.retention_in_days == 14
    error_message = "WAF 로그 그룹은 aws-waf-logs- 로 시작하고 14일 보관한다"
  }
}

run "ops_api_allowed_ips" {
  command = plan

  variables {
    ops_api_allowed_cidrs = ["203.0.113.10/32"]
  }

  assert {
    condition     = aws_wafv2_ip_set.ops_api.addresses == toset(["203.0.113.10/32"])
    error_message = "ops-api 는 등록한 IP 만 받는다"
  }
}

run "web_allowed_ips" {
  command = plan

  variables {
    ses_domain        = "example.com"
    web_allowed_cidrs = ["203.0.113.20/32"]
  }

  assert {
    condition     = aws_wafv2_ip_set.web.addresses == toset(["203.0.113.20/32"])
    error_message = "와치냥 Web 은 등록한 IP 만 받는다"
  }
}
