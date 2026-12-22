# 20-eks, 30-platform 이 terraform_remote_state 로 읽는 계약이다. 이름을 바꾸면 두 층도 함께 바꾼다
output "name" {
  value = var.name
}

output "region" {
  value = var.region
}

output "vpc_id" {
  value = module.network.vpc_id
}

output "private_subnet_ids_by_az" {
  value = module.network.private_subnet_ids_by_az
}

output "public_subnet_ids_by_az" {
  value = module.network.public_subnet_ids_by_az
}

output "private_route_table_id" {
  value = module.network.private_route_table_id
}

output "nat_eip_allocation_id" {
  value = module.network.nat_eip_allocation_id
}

output "node_security_group_id" {
  value = module.network.node_security_group_id
}

output "node_role_security_group_ids" {
  description = "노드그룹 이름 => 그 노드그룹 시작 템플릿에 더 붙일 보안 그룹. RDS 접근을 노드그룹별로 가른다"
  value       = module.network.node_role_security_group_ids
}

output "pod_identities" {
  description = "키 => namespace, service_account, role_arn"
  value       = module.pod_identity.identities
}

output "route53_zone_id" {
  value = var.route53_zone_id
}

output "certificate_arns" {
  description = "도메인 => ACM 인증서. gitops/maemusae 의 alb.certificateArns 에 앞의 둘, gitops/ops 의 alb.certificateArn 에 ops-api 를 넣는다"
  value       = { for i, domain in local.certificate_domains : domain => aws_acm_certificate_validation.this[i].certificate_arn }
}

output "waf_web_acl_arn" {
  description = "ALB Ingress 의 alb.ingress.kubernetes.io/wafv2-acl-arn 에 적을 값"
  value       = aws_wafv2_web_acl.alb.arn
}

# 아래는 gitops values 와 다른 레포 CI 설정에 옮겨 적을 값이다
output "nat_public_ip" {
  value = module.network.nat_public_ip
}

output "ecr_repository_urls" {
  value = { for k, r in aws_ecr_repository.this : k => r.repository_url }
}

output "ecr_push_role_arns" {
  description = "GitHub 저장소 => 그 저장소 CI 가 assume 할 역할 ARN"
  value       = { for k, r in aws_iam_role.ecr_push : k => r.arn }
}

output "security_scan_bucket" {
  description = "스캔 결과 버킷. 키는 security-scans/<저장소 이름>/<도구>/<YYYY-MM-DD>/<github_run_id>.json"
  value       = aws_s3_bucket.this["private"].bucket
}

output "security_scan_prefix" {
  value = "security-scans/"
}

output "security_scan_role_arns" {
  description = "GitHub 저장소 => 스캔 결과를 올릴 때 assume 할 역할 ARN"
  value       = { for k, r in aws_iam_role.scan_upload : k => r.arn }
}

output "bucket_names" {
  value = { for k, b in aws_s3_bucket.this : k => b.bucket }
}

output "databases" {
  description = "DB 키 => 접속 주소와 RDS 가 관리하는 마스터 비밀 ARN"
  value = {
    for k, db in module.rds : k => {
      address           = db.address
      port              = db.port
      db_name           = db.db_name
      master_secret_arn = db.master_secret_arn
    }
  }
}

output "prometheus_volume" {
  description = "gitops 의 Prometheus 정적 PV 에 넣을 볼륨 ID 와 AZ"
  value = {
    id = aws_ebs_volume.prometheus.id
    az = aws_ebs_volume.prometheus.availability_zone
  }
}

output "secret_reader_role_arns" {
  description = "서비스 => SecretStore 의 provider.aws.role 에 적을 역할"
  value       = { for k, r in aws_iam_role.secret_reader : k => r.arn }
}

output "app_secret_names" {
  value = [for s in aws_secretsmanager_secret.app : s.name]
}

output "ops_api_waf_web_acl_arn" {
  description = "gitops/ops 의 alb.wafAclArn 에 적을 값"
  value       = aws_wafv2_web_acl.ops_api.arn
}
