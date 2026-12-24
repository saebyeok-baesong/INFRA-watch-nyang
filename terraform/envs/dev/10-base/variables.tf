variable "aws_account_id" {
  description = "적용할 AWS 계정 ID. 공개 저장소라 파일에 두지 않고 TF_VAR_aws_account_id 로 넘긴다"
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "aws_account_id 는 12자리 숫자여야 한다."
  }
}

variable "region" {
  description = "AWS 리전"
  type        = string
  default     = "ap-northeast-2"
}

variable "name" {
  description = "VPC, 클러스터, 리소스 이름 접두사"
  type        = string
  default     = "maemusae"
}

variable "vpc_cidr" {
  description = "VPC CIDR"
  type        = string
  default     = "10.50.0.0/16"
}

variable "public_subnets" {
  description = "AZ => 퍼블릭 서브넷 CIDR (로드밸런서, NAT)"
  type        = map(string)
  default = {
    "ap-northeast-2a" = "10.50.200.0/24"
    "ap-northeast-2c" = "10.50.201.0/24"
  }
}

variable "private_subnets" {
  description = "AZ => 프라이빗 서브넷 CIDR (노드)"
  type        = map(string)
  default = {
    "ap-northeast-2a" = "10.50.0.0/20"
    "ap-northeast-2c" = "10.50.16.0/20"
  }
}

variable "db_subnets" {
  description = "AZ => DB 서브넷 CIDR (RDS). 기본 경로가 없는 라우팅 테이블을 쓴다"
  type        = map(string)
  default = {
    "ap-northeast-2a" = "10.50.100.0/24"
    "ap-northeast-2c" = "10.50.101.0/24"
  }
}

variable "rds_availability_zone" {
  description = "databases 에 AZ 를 따로 적지 않은 RDS 를 둘 AZ. service 는 app 노드와 같은 AZ 에 둬 AZ 간 전송 요금을 없앤다"
  type        = string
  default     = "ap-northeast-2a"

  validation {
    condition     = contains(keys(var.db_subnets), var.rds_availability_zone)
    error_message = "rds_availability_zone 은 db_subnets 의 AZ 중 하나여야 한다."
  }
}

variable "databases" {
  description = <<-EOT
    RDS PostgreSQL 인스턴스. 키가 DB 이름이 되고, identifier 가 없으면 식별자 접미사도 된다. ops 안의 watchnyang, litellm DB 는 terraform/sql/ops-db-roles.sql 이, watchnyang_web_demo 는 terraform/sql/web-demo-db.sql 이 만든다.
    node_group 은 이 RDS 에 접속할 수 있는 유일한 노드그룹이다(RDS 마다 보안 그룹을 따로 둔다).
    availability_zone 을 바꾸면 인스턴스를 새로 만든다. 이미 있는 RDS 는 docs/runbooks/rds-az-move.md 대로 먼저 옮긴 뒤 바꾼다.
  EOT
  type = map(object({
    node_group        = string
    identifier        = optional(string)
    availability_zone = optional(string)
    instance_class    = optional(string, "db.t4g.micro")
    allocated_storage = optional(number, 20)
    engine_version    = optional(string, "17")
  }))
  default = {
    # 서비스(Data Plane). 매무새 api, migrate, account-purge 가 app 노드에서 접속한다
    service = { node_group = "app" }
    # 와치냥(Control Plane). ops 노드와 같은 2c 에 둬 매무새 쪽 AZ 가 멈춰도 와치냥이 DB 를 쓴다
    ops = { node_group = "ops", availability_zone = "ap-northeast-2c", identifier = "watchnyang-ops" }
  }

  validation {
    condition     = alltrue([for k in ["service", "ops"] : contains(keys(var.databases), k)])
    error_message = "service 와 ops 는 빼지 않는다. LiteLLM 과 OPS 의 rds-db:connect 정책이 두 인스턴스를 가리킨다."
  }

  validation {
    condition     = alltrue([for db in values(var.databases) : db.availability_zone == null || contains(keys(var.db_subnets), coalesce(db.availability_zone, "-"))])
    error_message = "availability_zone 은 db_subnets 의 AZ 중 하나여야 한다."
  }
}

variable "rds_deletion_protection" {
  description = "RDS 삭제 방지. 프로젝트를 정리할 때만 false 로 바꿔 apply 한 뒤 destroy 한다"
  type        = bool
  default     = true
}

variable "rds_backup_retention_days" {
  description = "RDS 자동 백업 보존 기간(일)"
  type        = number
  default     = 7
}

variable "rds_alarm_thresholds" {
  description = "RDS CloudWatch 경보 기준. db.t4g.micro 의 max_connections 는 79 라 연결 기준은 그보다 낮아야 울린다"
  type = object({
    cpu_percent      = number
    free_storage_gib = number
    connections      = number
  })
  default = {
    cpu_percent      = 80
    free_storage_gib = 2
    connections      = 70
  }

  validation {
    condition     = var.rds_alarm_thresholds.connections < 79
    error_message = "연결 경보 기준은 db.t4g.micro 의 max_connections(79) 보다 낮아야 한다. 같거나 크면 경보가 울리지 않는다."
  }
}

variable "prometheus_volume" {
  description = "Prometheus 데이터용 상시 EBS. az 는 20-eks node_groups.platform.az 와 같아야 한다"
  type = object({
    az       = string
    size_gib = number
  })
  default = { az = "ap-northeast-2c", size_gib = 20 }

  validation {
    condition     = contains(keys(var.private_subnets), var.prometheus_volume.az)
    error_message = "prometheus_volume.az 는 노드 서브넷(private_subnets)의 AZ 중 하나여야 한다."
  }
}

variable "ecr_repositories" {
  description = "ECR 저장소 이름 => 그 저장소에 push 할 GitHub 저장소 (owner/repo). 줄을 지우면 저장소와 push 권한이 같이 빠진다"
  type        = map(string)
  default = {
    web = "saebyeok-baesong/SERVICE-maemusae"
    api = "saebyeok-baesong/SERVICE-maemusae"
    ops = "saebyeok-baesong/OPS-watch-nyang"
    # 와치냥 Web 의 프론트엔드와 백엔드. web, api 는 매무새 것이다
    ops-web     = "saebyeok-baesong/SERVICE-watch-nyang"
    ops-web-api = "saebyeok-baesong/SERVICE-watch-nyang"
    guardrail   = "saebyeok-baesong/SECURITY-watch-nyang"
  }
}

variable "ecr_keep_images" {
  description = "ECR 저장소마다 남길 최근 이미지 수"
  type        = number
  default     = 30
}

variable "ecr_keep_images_overrides" {
  description = "ECR 저장소 이름 => 남길 최근 이미지 수. 없으면 ecr_keep_images"
  type        = map(number)
  default = {
    guardrail = 5
  }
}

variable "github_oidc_repositories" {
  description = "GitHub 저장소(owner/repo) => OIDC sub 에 나오는 이름(owner@ID/repo@ID). 새 저장소는 sub 에 숫자 ID 가 붙는다. 값은 gh api repos/<owner>/<repo>/actions/oidc/customization/sub 의 sub_claim_prefix 에서 repo: 를 뺀 것"
  type        = map(string)
  default = {
    "saebyeok-baesong/SERVICE-maemusae"     = "saebyeok-baesong@360727125/SERVICE-maemusae@1469676846"
    "saebyeok-baesong/SERVICE-watch-nyang"  = "saebyeok-baesong@360727125/SERVICE-watch-nyang@1492490995"
    "saebyeok-baesong/OPS-watch-nyang"      = "saebyeok-baesong@360727125/OPS-watch-nyang@1470288960"
    "saebyeok-baesong/INFRA-watch-nyang"    = "saebyeok-baesong@360727125/INFRA-watch-nyang@1470289045"
    "saebyeok-baesong/SECURITY-watch-nyang" = "saebyeok-baesong@360727125/SECURITY-watch-nyang@1497183481"
  }
}

variable "ecr_push_ref" {
  description = "ECR push 역할을 assume 할 수 있는 git ref"
  type        = string
  default     = "refs/heads/main"
}

variable "app_secrets" {
  description = "Secrets Manager 비밀. <name>/<항목> 이름으로 만든다. 값은 사람이 CLI 로 넣고 External Secrets 가 클러스터로 옮긴다"
  type        = list(string)
  default     = ["api", "openai", "smtp", "discord", "github-rollback-app", "discord-alerts-webhook", "discord-security-webhook", "grafana", "argocd", "litellm"]
}

variable "llm_secrets" {
  description = "LiteLLM 비밀 이름. 값은 사람이 넣는다(docs/architecture.md \"LiteLLM\")"
  type        = list(string)
  default     = ["watchnyang/openai", "watchnyang/litellm", "watchnyang/ops-llm-key", "services/maemusae/llm-key"]
}

variable "ops_secrets" {
  description = "OPS 프로그램끼리 쓰는 토큰 비밀 이름. 값은 사람이 넣는다(docs/architecture.md \"gitops OPS\")"
  type        = list(string)
  # alertmanager-token 은 monitoring 이, maemusae-ingest-token 은 매무새 api 가 함께 읽어서 따로 둔다
  default = ["watchnyang/ops", "watchnyang/alertmanager-token", "watchnyang/maemusae-ingest-token", "watchnyang/web-demo"]
}

variable "security_scan_repositories" {
  description = "보안 스캔 결과를 private 버킷의 security-scans/<저장소 이름>/ 아래에 올릴 GitHub 저장소 (owner/repo)"
  type        = list(string)
  default = [
    "saebyeok-baesong/SERVICE-maemusae",
    "saebyeok-baesong/OPS-watch-nyang",
    "saebyeok-baesong/INFRA-watch-nyang",
  ]
}

variable "security_scan_retention_days" {
  description = "private 버킷 security-scans/ 객체 보존 기간(일)"
  type        = number
  default     = 90
}

variable "loki_retention_days" {
  description = "private 버킷 loki/ 객체 보존 기간(일)"
  type        = number
  default     = 14
}

variable "cloudtrail_retention_days" {
  description = "private 버킷 cloudtrail/ 객체 보존 기간(일)"
  type        = number
  default     = 365
}

variable "budget_limit_usd" {
  description = "월 예산(USD, 부가세 포함). 지원금 40만 원 ÷ 1,450원/USD"
  type        = number
  default     = 275
}

variable "alert_email" {
  description = "예산 알림과 RDS 경보를 받을 메일 주소. 공개 저장소라 TF_VAR_alert_email 로 넘긴다"
  type        = string
}

variable "ses_domain" {
  description = "서비스 도메인. SES 와 ACM 인증서에 쓴다. 비우면 만들지 않는다"
  type        = string
  default     = "watchnyang.click"
}

variable "route53_zone_id" {
  description = "도메인의 Route53 호스팅 영역 ID. 비우면 ExternalDNS 역할과 SES DKIM 레코드를 만들지 않는다"
  type        = string
  default     = "Z09189762Q0STGW9W606H"
}

variable "eks_sweep_repository" {
  description = "eks.yml 이 있는 저장소 (owner/repo). EventBridge 가 이 저장소의 sweep 을 정시에 부른다"
  type        = string
  default     = "saebyeok-baesong/INFRA-watch-nyang"
}

variable "coretime_probe" {
  description = "코어타임에 클러스터 밖에서 서비스 주소를 여는 점검. paths 는 매무새 주소 뒤에 붙는다. 창은 eks.sh 의 UP_AT(13:40)+올리기와 앱 배포(약 20분) 뒤부터 CORE_END(17:30) 전까지(KST, 평일)"
  type = object({
    paths        = list(string)
    window_start = string
    window_end   = string
  })
  default = {
    # / 는 ALB 와 web, /api/auth/terms 는 api 와 service DB 까지 지난다
    paths        = ["/", "/api/auth/terms"]
    window_start = "14:10"
    window_end   = "17:25"
  }

  validation {
    condition     = length(var.coretime_probe.paths) > 0 && alltrue([for p in var.coretime_probe.paths : startswith(p, "/")])
    error_message = "paths 는 / 로 시작하는 경로 하나 이상."
  }

  validation {
    condition     = can(regex("^([01][0-9]|2[0-3]):[0-5][0-9]$", var.coretime_probe.window_start)) && can(regex("^([01][0-9]|2[0-3]):[0-5][0-9]$", var.coretime_probe.window_end)) && try(tonumber(replace(var.coretime_probe.window_start, ":", "")) < tonumber(replace(var.coretime_probe.window_end, ":", "")), false)
    error_message = "창은 HH:MM 이고 시작이 끝보다 앞이어야 한다."
  }
}

variable "waf_rate_limit" {
  description = "한 IP 가 5분 동안 보낼 수 있는 요청 수. 넘으면 WAF 가 기록한다"
  type        = number
  default     = 2000
}

variable "web_allowed_cidrs" {
  description = "와치냥 Web(watchnyang.click)을 볼 수 있는 IP/32. CI 저장소 변수 WEB_ALLOWED_CIDRS 가 넘긴다. 비우면 모두 막는다"
  type        = list(string)
  default     = []
}

variable "ops_api_allowed_cidrs" {
  description = "밖에서 ops-api 를 부를 수 있는 IP/32. CI 저장소 변수 OPS_API_ALLOWED_CIDRS 가 넘긴다"
  type        = list(string)
  default     = []
}
