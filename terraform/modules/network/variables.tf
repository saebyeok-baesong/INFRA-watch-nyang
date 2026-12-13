variable "name" {
  description = "리소스 이름 접두사"
  type        = string
}

variable "region" {
  description = "S3 endpoint 서비스 이름에 쓰는 리전"
  type        = string
}

variable "vpc_cidr" {
  description = "VPC CIDR"
  type        = string
}

variable "public_subnets" {
  description = "AZ => 퍼블릭 서브넷 CIDR (로드밸런서, NAT). ALB 가 AZ 2개를 요구한다"
  type        = map(string)

  validation {
    condition     = length(var.public_subnets) >= 2
    error_message = "퍼블릭 서브넷은 AZ 2개 이상이어야 한다."
  }
}

variable "nlb_availability_zone" {
  description = "Traefik 의 NLB 를 둔 AZ. 이 퍼블릭 서브넷만 노드에 접속할 수 있다. NLB 를 ALB 로 바꾸면 함께 지운다"
  type        = string
}

variable "private_subnets" {
  description = "AZ => 프라이빗 서브넷 CIDR (노드). EKS 컨트롤 플레인이 AZ 2개를 요구한다"
  type        = map(string)

  validation {
    condition     = length(var.private_subnets) >= 2
    error_message = "프라이빗 서브넷은 AZ 2개 이상이어야 한다."
  }
}

variable "rds_access" {
  description = "RDS 이름(10-base databases 의 키) => 접속을 허용할 노드그룹 이름. RDS 마다 보안 그룹을 따로 만든다"
  type        = map(string)
}

variable "db_subnets" {
  description = "AZ => DB 서브넷 CIDR (RDS). RDS 서브넷 그룹이 AZ 2개를 요구한다"
  type        = map(string)

  validation {
    condition     = length(var.db_subnets) >= 2
    error_message = "DB 서브넷은 AZ 2개 이상이어야 한다."
  }
}
