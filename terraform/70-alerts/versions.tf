# 70-alerts: SLO 알람과 Slack 알림 경로.
# 클러스터와 함께 켜고 끈다. 복원: 40 → 50 → 70, 정리: 70 → 50 → 40.
# (클러스터를 지운 동안 "사이트 접속 불가" 알람이 계속 울리지 않게 하기 위해)
terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  backend "s3" {
    key = "70-alerts/terraform.tfstate"
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = var.project
      Layer     = "70-alerts"
      ManagedBy = "terraform"
    }
  }
}

# CloudFront 와 Route 53 상태 검사 지표는 us-east-1 에만 있다. 알람은 지표와 같은 리전에 있어야 한다.
provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"

  default_tags {
    tags = {
      Project   = var.project
      Layer     = "70-alerts"
      ManagedBy = "terraform"
    }
  }
}
