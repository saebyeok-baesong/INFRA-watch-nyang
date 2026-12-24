# ALB 앞의 WAF. ALB 는 LB Controller 가 만들고 Ingress annotation 에 이 ARN 을 적어 붙인다.
# 클러스터를 지워도 ARN 과 로그가 남게 이 층에 둔다.
# ops-api 호스트는 막는다. 등록한 IP 만 받고, 그 IP 도 5분에 300번을 넘으면 막는다. 와치냥 Web 호스트도 등록한 IP 만 받는다.
# 나머지 규칙은 기록만 한다(count). 공통 규칙은 8KB 가 넘는 본문을 막아 문서 올리기(10MB)가 실패할 수 있다.
# 로그에서 정상 요청이 걸리는 규칙을 확인하고 예외를 둔 뒤 차단으로 바꾼다
locals {
  # 우선순위 순서. 이름은 AWS 관리형 규칙 그룹이다
  waf_managed_rules = {
    AWSManagedRulesAmazonIpReputationList = 10
    AWSManagedRulesKnownBadInputsRuleSet  = 20
    AWSManagedRulesCommonRuleSet          = 30
  }
}

resource "aws_wafv2_web_acl" "alb" {
  name        = "watchnyang-edge"
  description = "watchnyang ALB. ops-api and web hosts blocked except registered IPs, other rules count only"
  scope       = "REGIONAL"

  default_action {
    allow {}
  }

  rule {
    name     = "ops-api-unregistered-ip"
    priority = 1

    action {
      block {}
    }

    statement {
      and_statement {
        statement {
          byte_match_statement {
            search_string         = local.ops_api_domain
            positional_constraint = "STARTS_WITH"

            field_to_match {
              single_header {
                name = "host"
              }
            }

            text_transformation {
              priority = 0
              type     = "LOWERCASE"
            }
          }
        }

        statement {
          not_statement {
            statement {
              ip_set_reference_statement {
                arn = aws_wafv2_ip_set.ops_api.arn
              }
            }
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "ops-api-unregistered-ip"
      sampled_requests_enabled   = false
    }
  }

  rule {
    name     = "ops-api-rate-per-ip"
    priority = 2

    action {
      block {}
    }

    statement {
      rate_based_statement {
        limit                 = 300
        evaluation_window_sec = 300
        aggregate_key_type    = "IP"

        scope_down_statement {
          byte_match_statement {
            search_string         = local.ops_api_domain
            positional_constraint = "STARTS_WITH"

            field_to_match {
              single_header {
                name = "host"
              }
            }

            text_transformation {
              priority = 0
              type     = "LOWERCASE"
            }
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "ops-api-rate-per-ip"
      sampled_requests_enabled   = false
    }
  }

  dynamic "rule" {
    for_each = var.ses_domain == "" ? [] : [var.ses_domain]
    content {
      name     = "web-unregistered-ip"
      priority = 3

      action {
        block {}
      }

      statement {
        and_statement {
          statement {
            byte_match_statement {
              search_string         = rule.value
              positional_constraint = "STARTS_WITH"

              field_to_match {
                single_header {
                  name = "host"
                }
              }

              text_transformation {
                priority = 0
                type     = "LOWERCASE"
              }
            }
          }

          statement {
            not_statement {
              statement {
                ip_set_reference_statement {
                  arn = aws_wafv2_ip_set.web.arn
                }
              }
            }
          }
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "web-unregistered-ip"
        sampled_requests_enabled   = false
      }
    }
  }

  dynamic "rule" {
    for_each = local.waf_managed_rules
    content {
      name     = rule.key
      priority = rule.value

      override_action {
        count {}
      }

      statement {
        managed_rule_group_statement {
          vendor_name = "AWS"
          name        = rule.key
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = rule.key
        sampled_requests_enabled   = false
      }
    }
  }

  # 한 IP 가 5분에 보낸 요청 수
  rule {
    name     = "rate-per-ip"
    priority = 40

    action {
      count {}
    }

    statement {
      rate_based_statement {
        limit                 = var.waf_rate_limit
        evaluation_window_sec = 300
        aggregate_key_type    = "IP"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "rate-per-ip"
      sampled_requests_enabled   = false
    }
  }

  # 샘플 요청은 아래 로그와 달리 헤더와 쿼리를 가리지 않아 끈다
  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "watchnyang-edge"
    sampled_requests_enabled   = false
  }
}

# 와치냥 Web(watchnyang.click)을 볼 수 있는 IP
resource "aws_wafv2_ip_set" "web" {
  name               = "watchnyang-web"
  scope              = "REGIONAL"
  ip_address_version = "IPV4"
  addresses          = var.web_allowed_cidrs
}

# WAF 로그 그룹 이름은 aws-waf-logs- 로 시작해야 한다
resource "aws_cloudwatch_log_group" "waf" {
  name              = "aws-waf-logs-watchnyang-edge"
  retention_in_days = 14
}

# 14일 보관이 끝나면 지운다
resource "aws_cloudwatch_log_group" "maemusae_alb_waf" {
  name              = "aws-waf-logs-maemusae-alb"
  retention_in_days = 14
}

# 토큰과 개인정보가 들어갈 수 있는 자리를 가린다. 비밀번호 재설정 링크는 쿼리에 토큰이 있고 referer 로도 넘어온다
resource "aws_wafv2_web_acl_logging_configuration" "alb" {
  resource_arn            = aws_wafv2_web_acl.alb.arn
  log_destination_configs = [aws_cloudwatch_log_group.waf.arn]

  dynamic "redacted_fields" {
    for_each = toset(["authorization", "cookie", "referer"])
    content {
      single_header {
        name = redacted_fields.key
      }
    }
  }

  redacted_fields {
    query_string {}
  }
}

moved {
  from = aws_wafv2_web_acl.alb["watchnyang-edge"]
  to   = aws_wafv2_web_acl.alb
}

moved {
  from = aws_cloudwatch_log_group.waf["watchnyang-edge"]
  to   = aws_cloudwatch_log_group.waf
}

moved {
  from = aws_cloudwatch_log_group.waf["maemusae-alb"]
  to   = aws_cloudwatch_log_group.maemusae_alb_waf
}

moved {
  from = aws_wafv2_web_acl_logging_configuration.alb["watchnyang-edge"]
  to   = aws_wafv2_web_acl_logging_configuration.alb
}
