# 클러스터 밖에서 장애 이벤트와 보안 결과를 보내는 ops-api ALB 앞의 WAF.
# 매무새 ALB 와 달리 차단한다. 등록한 IP 만 받고, 그 IP 도 5분에 300번을 넘으면 막는다
resource "aws_wafv2_ip_set" "ops_api" {
  name               = "watchnyang-ops-api"
  scope              = "REGIONAL"
  ip_address_version = "IPV4"
  addresses          = var.ops_api_allowed_cidrs
}

resource "aws_wafv2_web_acl" "ops_api" {
  name        = "watchnyang-ops-api"
  description = "watchnyang ops-api ALB. Registered IPs only, rate limited"
  scope       = "REGIONAL"

  default_action {
    block {}
  }

  rule {
    name     = "rate-per-ip"
    priority = 10

    action {
      block {}
    }

    statement {
      rate_based_statement {
        limit                 = 300
        evaluation_window_sec = 300
        aggregate_key_type    = "IP"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "ops-api-rate-per-ip"
      sampled_requests_enabled   = false
    }
  }

  rule {
    name     = "allowed-ip"
    priority = 20

    action {
      allow {}
    }

    statement {
      ip_set_reference_statement {
        arn = aws_wafv2_ip_set.ops_api.arn
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "ops-api-allowed-ip"
      sampled_requests_enabled   = false
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "watchnyang-ops-api"
    sampled_requests_enabled   = false
  }
}

resource "aws_cloudwatch_log_group" "ops_api_waf" {
  name              = "aws-waf-logs-watchnyang-ops-api"
  retention_in_days = 14
}

resource "aws_wafv2_web_acl_logging_configuration" "ops_api" {
  resource_arn            = aws_wafv2_web_acl.ops_api.arn
  log_destination_configs = [aws_cloudwatch_log_group.ops_api_waf.arn]

  redacted_fields {
    single_header {
      name = "authorization"
    }
  }
}
