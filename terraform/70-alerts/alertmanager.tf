# 클러스터 안의 알람(지연 SLO, 중복 예약)은 Prometheus 가 판정하고 Alertmanager 가 SNS 로 보낸다.
# 같은 SNS → Slack 경로를 쓴다. 최소 권한: 서울 알림 주제 하나에 발행만 허용한다.
data "aws_iam_policy_document" "alertmanager" {
  statement {
    sid       = "PublishAlerts"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]
  }
}

resource "aws_iam_role" "alertmanager" {
  name               = "${var.project}-alertmanager"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_trust.json
}

resource "aws_iam_role_policy" "alertmanager" {
  name   = "publish-alerts"
  role   = aws_iam_role.alertmanager.id
  policy = data.aws_iam_policy_document.alertmanager.json
}

# 서비스 어카운트 이름은 클러스터에서 확인했다 (kube-prometheus-stack, 릴리스 이름 kps).
# 연결 후에 만들어진 파드만 자격 증명을 받는다. 이미 떠 있으면 Alertmanager 파드를 재시작해야 한다.
resource "aws_eks_pod_identity_association" "alertmanager" {
  cluster_name    = local.cluster_name
  namespace       = "monitoring"
  service_account = "kps-kube-prometheus-stack-alertmanager"
  role_arn        = aws_iam_role.alertmanager.arn
}
