data "terraform_remote_state" "eks" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "40-eks/terraform.tfstate"
    region = var.region
  }
}

data "terraform_remote_state" "edge" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "60-edge/terraform.tfstate"
    region = var.region
  }
}

locals {
  cluster_name    = data.terraform_remote_state.eks.outputs.cluster_name
  distribution_id = data.terraform_remote_state.edge.outputs.cloudfront_distribution_id

  # 오류 예산 소진 속도 기준 (%). 0.5% × 14.4 = 7.2%, 0.5% × 6 = 3%
  fast_burn_threshold = var.availability_slo_error_budget_percent * 14.4
  slow_burn_threshold = var.availability_slo_error_budget_percent * 6
}

# Pod Identity 신뢰 정책 (50-platform 과 같다).
data "aws_iam_policy_document" "pod_identity_trust" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}
