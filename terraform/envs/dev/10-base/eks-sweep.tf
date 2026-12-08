# GitHub 예약 실행은 자주 빠져서 코어타임 끝(17:30 KST)과 연장 한도(22:00 KST) 뒤에 eks.yml sweep 을 정시에 부른다
# 토큰은 state 에 남지 않게 CLI 로 넣는다 (README)
resource "aws_cloudwatch_event_connection" "github" {
  name               = "${var.name}-github-actions"
  authorization_type = "API_KEY"

  auth_parameters {
    api_key {
      key   = "Authorization"
      value = "Bearer unset"
    }
  }

  lifecycle {
    ignore_changes = [auth_parameters]
  }
}

resource "aws_cloudwatch_event_api_destination" "eks_sweep" {
  name                             = "${var.name}-eks-sweep"
  connection_arn                   = aws_cloudwatch_event_connection.github.arn
  invocation_endpoint              = "https://api.github.com/repos/${var.eks_sweep_repository}/actions/workflows/eks.yml/dispatches"
  http_method                      = "POST"
  invocation_rate_limit_per_second = 1
}

resource "aws_cloudwatch_event_rule" "eks_sweep" {
  name                = "${var.name}-eks-sweep"
  schedule_expression = "cron(30 8,13 * * ? *)"
}

resource "aws_iam_role" "eks_sweep_trigger" {
  name = "${var.name}-eks-sweep-trigger"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "events.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "eks_sweep_trigger" {
  name = "eks-sweep-trigger"
  role = aws_iam_role.eks_sweep_trigger.id
  policy = templatefile("${local.policy_dir}/eks-sweep-trigger.json.tftpl", {
    api_destination_arn = aws_cloudwatch_event_api_destination.eks_sweep.arn
  })
}

resource "aws_cloudwatch_event_target" "eks_sweep" {
  rule     = aws_cloudwatch_event_rule.eks_sweep.name
  arn      = aws_cloudwatch_event_api_destination.eks_sweep.arn
  role_arn = aws_iam_role.eks_sweep_trigger.arn
  input    = jsonencode({ ref = "main", inputs = { action = "sweep" } })

  http_target {
    header_parameters = {
      Accept                 = "application/vnd.github+json"
      "X-GitHub-Api-Version" = "2022-11-28"
    }
  }

  retry_policy {
    maximum_event_age_in_seconds = 3600
    maximum_retry_attempts       = 10
  }
}
