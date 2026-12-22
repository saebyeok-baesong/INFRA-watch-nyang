resource "aws_ecr_repository" "this" {
  for_each = var.ecr_repositories

  name = each.key
  # 같은 태그를 다시 push 해서 다른 이미지가 올라가는 것을 막는다
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "this" {
  for_each = aws_ecr_repository.this

  repository = each.value.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "keep last ${lookup(var.ecr_keep_images_overrides, each.key, var.ecr_keep_images)} images"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = lookup(var.ecr_keep_images_overrides, each.key, var.ecr_keep_images) }
      action       = { type = "expire" }
    }]
  })
}

resource "aws_secretsmanager_secret" "app" {
  for_each = toset(var.app_secrets)

  name = "${var.name}/${each.key}"
}

# LiteLLM 키. 실제 OpenAI 키는 LiteLLM 만 읽고(와치냥 watchnyang/openai, 매무새 maemusae/openai), 앱은 가상 키를 받는다
resource "aws_secretsmanager_secret" "llm" {
  for_each = toset(var.llm_secrets)

  name = each.key
}

resource "aws_secretsmanager_secret" "ops" {
  for_each = toset(var.ops_secrets)

  name = each.key
}

resource "aws_sesv2_email_identity" "report" {
  count = var.ses_domain == "" ? 0 : 1

  email_identity = var.ses_domain

  dkim_signing_attributes {
    next_signing_key_length = "RSA_2048_BIT"
  }
}

# Easy DKIM 은 토큰을 늘 3개 준다
resource "aws_route53_record" "ses_dkim" {
  count = var.ses_domain != "" && var.route53_zone_id != "" ? 3 : 0

  zone_id = var.route53_zone_id
  name    = "${aws_sesv2_email_identity.report[0].dkim_signing_attributes[0].tokens[count.index]}._domainkey.${var.ses_domain}"
  type    = "CNAME"
  ttl     = 1800
  records = ["${aws_sesv2_email_identity.report[0].dkim_signing_attributes[0].tokens[count.index]}.dkim.amazonses.com"]
}

locals {
  # 도메인 그대로는 와치냥 Web, maemusae. 는 매무새가 쓴다
  service_domain = "maemusae.${var.ses_domain}"
  ops_api_domain = "ops-api.${var.ses_domain}"
  # 한 인증서에 이름을 더하면 새로 만들어져 ARN 이 바뀐다. ALB Ingress 가 ARN 을 적어 두고 있어 따로 만든다
  certificate_domains = var.ses_domain != "" && var.route53_zone_id != "" ? [var.ses_domain, local.service_domain, local.ops_api_domain] : []
}

# 로드밸런서의 TLS 리스너가 쓸 인증서. 검증 레코드를 남겨 두어야 자동 갱신된다
resource "aws_acm_certificate" "this" {
  count = length(local.certificate_domains)

  domain_name       = local.certificate_domains[count.index]
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "acm_validation" {
  count = length(aws_acm_certificate.this)

  zone_id = var.route53_zone_id
  name    = tolist(aws_acm_certificate.this[count.index].domain_validation_options)[0].resource_record_name
  type    = tolist(aws_acm_certificate.this[count.index].domain_validation_options)[0].resource_record_type
  ttl     = 300
  records = [tolist(aws_acm_certificate.this[count.index].domain_validation_options)[0].resource_record_value]
}

resource "aws_acm_certificate_validation" "this" {
  count = length(aws_acm_certificate.this)

  certificate_arn         = aws_acm_certificate.this[count.index].arn
  validation_record_fqdns = [aws_route53_record.acm_validation[count.index].fqdn]
}

resource "aws_sns_topic" "alerts" {
  name = "${var.name}-alerts"
}

# 메일로 온 확인 링크를 눌러야 구독이 시작된다
resource "aws_sns_topic_subscription" "alerts_email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

locals {
  discord_alerts = "${var.name}-discord-alerts"
}

data "archive_file" "discord_alerts" {
  type        = "zip"
  source_file = "${path.module}/../../../lambda/discord-alerts/main.py"
  output_path = "${path.module}/.terraform/discord-alerts.zip"
}

data "aws_iam_policy_document" "lambda_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "discord_alerts" {
  name               = local.discord_alerts
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

resource "aws_iam_role_policy" "discord_alerts" {
  name = "discord-alerts"
  role = aws_iam_role.discord_alerts.id
  policy = templatefile("${local.policy_dir}/discord-alerts.json.tftpl", {
    log_group_arn      = aws_cloudwatch_log_group.discord_alerts.arn
    webhook_secret_arn = aws_secretsmanager_secret.app["discord-alerts-webhook"].arn
  })
}

resource "aws_cloudwatch_log_group" "discord_alerts" {
  name              = "/aws/lambda/${local.discord_alerts}"
  retention_in_days = 14
}

# alerts 주제의 RDS 경보와 이벤트를 메일과 함께 Discord 로도 보낸다. 웹훅 URL 은 비밀에 두고 실행 중에 읽는다
resource "aws_lambda_function" "discord_alerts" {
  function_name    = local.discord_alerts
  role             = aws_iam_role.discord_alerts.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "main.handler"
  filename         = data.archive_file.discord_alerts.output_path
  source_code_hash = data.archive_file.discord_alerts.output_base64sha256
  timeout          = 15

  environment {
    variables = {
      WEBHOOK_SECRET_ID = aws_secretsmanager_secret.app["discord-alerts-webhook"].arn
    }
  }

  depends_on = [aws_cloudwatch_log_group.discord_alerts, aws_iam_role_policy.discord_alerts]
}

resource "aws_lambda_permission" "discord_alerts" {
  statement_id  = "sns"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.discord_alerts.function_name
  principal     = "sns.amazonaws.com"
  source_arn    = aws_sns_topic.alerts.arn
}

resource "aws_sns_topic_subscription" "alerts_discord" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "lambda"
  endpoint  = aws_lambda_function.discord_alerts.arn

  depends_on = [aws_lambda_permission.discord_alerts]
}

locals {
  # 버킷 정책이 트레일 ARN 을 조건에 쓰고 트레일은 버킷 정책이 있어야 만들어져서, ARN 을 이름으로 미리 짓는다
  trail_arn = "arn:aws:cloudtrail:${var.region}:${var.aws_account_id}:trail/${var.name}"
}

data "aws_iam_policy_document" "private_bucket" {
  statement {
    actions   = ["s3:GetBucketAcl"]
    resources = [aws_s3_bucket.this["private"].arn]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceArn"
      values   = [local.trail_arn]
    }
  }

  statement {
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.this["private"].arn}/cloudtrail/AWSLogs/${var.aws_account_id}/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceArn"
      values   = [local.trail_arn]
    }
  }
}

resource "aws_s3_bucket_policy" "private" {
  bucket = aws_s3_bucket.this["private"].id
  policy = data.aws_iam_policy_document.private_bucket.json
}

resource "aws_cloudtrail" "this" {
  name                          = var.name
  s3_bucket_name                = aws_s3_bucket.this["private"].id
  s3_key_prefix                 = "cloudtrail"
  is_multi_region_trail         = true
  include_global_service_events = true
  enable_log_file_validation    = true

  depends_on = [aws_s3_bucket_policy.private]
}

resource "aws_budgets_budget" "monthly" {
  name         = "${var.name}-monthly"
  budget_type  = "COST"
  time_unit    = "MONTHLY"
  limit_amount = tostring(var.budget_limit_usd)
  limit_unit   = "USD"

  cost_types {
    include_credit   = false
    include_discount = false
    include_refund   = false
  }

  dynamic "notification" {
    for_each = toset([50, 70, 100])
    content {
      notification_type          = "ACTUAL"
      threshold                  = notification.value
      threshold_type             = "PERCENTAGE"
      comparison_operator        = "GREATER_THAN"
      subscriber_email_addresses = [var.alert_email]
    }
  }
}

# api 가 SES SMTP 로 가입 인증 메일을 보낸다. SMTP 비밀번호가 되는 액세스 키는 state 에 남지 않게 CLI 로 만든다 (README)
resource "aws_iam_user" "ses_smtp" {
  count = length(aws_sesv2_email_identity.report)

  name = "${var.name}-ses-smtp"
}

resource "aws_iam_user_policy" "ses_smtp" {
  count = length(aws_iam_user.ses_smtp)

  user = aws_iam_user.ses_smtp[0].name
  policy = templatefile("${local.policy_dir}/ses-smtp.json.tftpl", {
    identity_arn = aws_sesv2_email_identity.report[0].arn
    from_address = "no-reply@${var.ses_domain}"
  })
}
