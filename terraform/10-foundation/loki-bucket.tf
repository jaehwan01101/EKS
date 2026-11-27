# Loki 로그 저장용 S3 버킷.
# 클러스터 레이어(30/40/50)를 지워도 로그가 남도록, 지우지 않는 10-foundation 에 둔다.
# 접근 권한(Pod Identity)은 클러스터가 있어야 하므로 50-platform 의 loki.tf 에 있다.
data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "loki" {
  bucket = "${var.project}-loki-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket_ownership_controls" "loki" {
  bucket = aws_s3_bucket.loki.id
  rule {
    object_ownership = "BucketOwnerEnforced" # ACL 을 쓰지 않는다
  }
}

resource "aws_s3_bucket_public_access_block" "loki" {
  bucket                  = aws_s3_bucket.loki.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "loki" {
  bucket = aws_s3_bucket.loki.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# 보관 기간은 Loki 의 compactor 가 지킨다 (7일, values/loki.yaml 의 retention_period).
# 이 규칙은 compactor 가 멈췄을 때를 대비한 안전망이다. 7일보다 길어야 Loki 색인이 깨지지 않는다.
resource "aws_s3_bucket_lifecycle_configuration" "loki" {
  bucket = aws_s3_bucket.loki.id
  rule {
    id     = "expire-after-14-days"
    status = "Enabled"
    filter {}
    expiration {
      days = 14
    }
  }
}
