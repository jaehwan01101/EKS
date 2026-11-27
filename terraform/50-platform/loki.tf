# Loki: 로그를 10-foundation 의 S3 버킷에 저장한다.
# 최소 권한: 그 버킷 하나의 목록 보기, 객체 읽기/쓰기/삭제만 허용한다. 삭제는 compactor 의 보관 기간(7일) 정리에 필요하다.
data "aws_iam_policy_document" "loki" {
  statement {
    sid       = "ListLokiBucket"
    actions   = ["s3:ListBucket"]
    resources = [local.loki_bucket_arn]
  }

  statement {
    sid       = "ReadWriteLokiObjects"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${local.loki_bucket_arn}/*"]
  }
}

resource "aws_iam_role" "loki" {
  name               = "${var.project}-loki"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_trust.json
}

resource "aws_iam_role_policy" "loki" {
  name   = "read-write-loki-bucket"
  role   = aws_iam_role.loki.id
  policy = data.aws_iam_policy_document.loki.json
}

# 서비스 어카운트 monitoring/loki 는 Loki Helm 차트가 만든다 (릴리스 이름 loki → 이름 loki).
resource "aws_eks_pod_identity_association" "loki" {
  cluster_name    = local.cluster_name
  namespace       = "monitoring"
  service_account = "loki"
  role_arn        = aws_iam_role.loki.arn
}
