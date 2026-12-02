terraform {
  required_version = ">= 1.11.1, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.71"
    }
  }

  # state 버킷 자체를 만드는 층이다. 새 계정에서는 이 줄을 빼고 로컬 state 로 한 번 적용한 뒤 옮긴다 (README)
  backend "s3" {}
}
