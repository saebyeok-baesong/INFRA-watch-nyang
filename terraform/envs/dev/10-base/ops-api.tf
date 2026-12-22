# 밖에서 ops-api 를 부를 수 있는 IP. waf.tf 의 ops-api 규칙이 쓴다
resource "aws_wafv2_ip_set" "ops_api" {
  name               = "watchnyang-ops-api"
  scope              = "REGIONAL"
  ip_address_version = "IPV4"
  addresses          = var.ops_api_allowed_cidrs
}

# 14일 보관이 끝나면 지운다
resource "aws_cloudwatch_log_group" "ops_api_waf" {
  name              = "aws-waf-logs-watchnyang-ops-api"
  retention_in_days = 14
}
