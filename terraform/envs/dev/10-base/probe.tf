# 클러스터 전체 장애 감지. 와치냥은 클러스터 안에 있어 클러스터가 통째로 멈추면 알릴 수 없다.
# 늘 켜 둔 이 층에서 Lambda 가 코어타임에 5분마다 서비스 주소를 열고 결과를 지표로 남긴다.
# 경보는 상태가 바뀔 때만 기존 alerts 주제(메일, Discord)로 간다. 도메인이 없으면 만들지 않는다
locals {
  probe_enabled   = var.ses_domain != ""
  probe_name      = "${var.name}-coretime-probe"
  probe_namespace = "WatchNyang/Probe"
}

data "archive_file" "coretime_probe" {
  count = local.probe_enabled ? 1 : 0

  type        = "zip"
  source_file = "${path.module}/../../../lambda/coretime-probe/main.py"
  output_path = "${path.module}/.terraform/coretime-probe.zip"
}

resource "aws_cloudwatch_log_group" "coretime_probe" {
  count = local.probe_enabled ? 1 : 0

  name              = "/aws/lambda/${local.probe_name}"
  retention_in_days = 14
}

resource "aws_iam_role" "coretime_probe" {
  count = local.probe_enabled ? 1 : 0

  name               = local.probe_name
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

resource "aws_iam_role_policy" "coretime_probe" {
  count = local.probe_enabled ? 1 : 0

  name = "coretime-probe"
  role = aws_iam_role.coretime_probe[0].id
  policy = templatefile("${local.policy_dir}/coretime-probe.json.tftpl", {
    log_group_arn    = aws_cloudwatch_log_group.coretime_probe[0].arn
    metric_namespace = local.probe_namespace
  })
}

resource "aws_lambda_function" "coretime_probe" {
  count = local.probe_enabled ? 1 : 0

  function_name    = local.probe_name
  role             = aws_iam_role.coretime_probe[0].arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "main.handler"
  filename         = data.archive_file.coretime_probe[0].output_path
  source_code_hash = data.archive_file.coretime_probe[0].output_base64sha256
  # 주소마다 최대 3번, 10초 간격, 10초 제한
  timeout = 120

  environment {
    variables = {
      URLS             = jsonencode([for p in var.coretime_probe.paths : "https://${local.service_domain}${p}"])
      WINDOW_START     = var.coretime_probe.window_start
      WINDOW_END       = var.coretime_probe.window_end
      METRIC_NAMESPACE = local.probe_namespace
      SITE             = local.service_domain
    }
  }

  depends_on = [aws_cloudwatch_log_group.coretime_probe, aws_iam_role_policy.coretime_probe]
}

data "aws_iam_policy_document" "scheduler_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["scheduler.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [var.aws_account_id]
    }
  }
}

resource "aws_iam_role" "coretime_probe_scheduler" {
  count = local.probe_enabled ? 1 : 0

  name               = "${local.probe_name}-scheduler"
  assume_role_policy = data.aws_iam_policy_document.scheduler_trust.json
}

resource "aws_iam_role_policy" "coretime_probe_scheduler" {
  count = local.probe_enabled ? 1 : 0

  name = "invoke-coretime-probe"
  role = aws_iam_role.coretime_probe_scheduler[0].id
  policy = templatefile("${local.policy_dir}/coretime-probe-scheduler.json.tftpl", {
    function_arn = aws_lambda_function.coretime_probe[0].arn
  })
}

# 평일 낮에만 5분마다 부른다. 정확한 창(window_start 부터 window_end 전까지)은 함수가 다시 거른다
resource "aws_scheduler_schedule" "coretime_probe" {
  count = local.probe_enabled ? 1 : 0

  name                         = local.probe_name
  schedule_expression          = "cron(0/5 13-17 ? * MON-FRI *)"
  schedule_expression_timezone = "Asia/Seoul"

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = aws_lambda_function.coretime_probe[0].arn
    role_arn = aws_iam_role.coretime_probe_scheduler[0].arn

    retry_policy {
      maximum_retry_attempts = 0
    }
  }
}

# 10분 연속(점검 2번) 실패하면 울린다. 코어타임 밖에는 지표가 없어 정상으로 본다
resource "aws_cloudwatch_metric_alarm" "coretime_probe" {
  count = local.probe_enabled ? 1 : 0

  alarm_name          = local.probe_name
  alarm_description   = <<-EOT
    [긴급] 매무새: 밖에서 접속되지 않습니다
    **영향** 고객이 https://${local.service_domain} 을 열지 못합니다
    **할 일** 클러스터가 켜져 있는지 GitHub Actions 의 eks 실행 기록을 먼저 확인하세요. 켜져 있으면 NLB, Traefik, Argo CD 순서로 봅니다
  EOT
  namespace           = local.probe_namespace
  metric_name         = "Healthy"
  dimensions          = { Site = local.service_domain }
  statistic           = "Minimum"
  period              = 300
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}
