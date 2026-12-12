output "identities" {
  description = "키 => namespace, service_account, role_arn. 20-eks 가 이 표대로 Pod Identity 연결을 만든다"
  value = {
    for k, v in var.identities : k => {
      namespace       = v.namespace
      service_account = v.service_account
      role_arn        = aws_iam_role.this[k].arn
    }
  }
}

output "policies" {
  description = "키 => 역할에 붙는 인라인 정책 JSON"
  value       = { for k, p in aws_iam_role_policy.this : k => p.policy }
}
