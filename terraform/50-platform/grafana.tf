# Grafana: CloudWatch 를 데이터 소스로 읽는다 (ALB 지표, 나중에 RDS 로그).
# 최소 권한: 읽기 동작만 허용한다. 쓰기, 삭제, 알람 변경은 불가.
# CloudWatch 지표 읽기 API 는 자원 단위로 제한할 수 없어서 resources 는 "*" 이고, 동작(actions)으로 제한한다.
data "aws_iam_policy_document" "grafana_cloudwatch" {
  statement {
    sid = "ReadCloudWatchMetrics"
    actions = [
      "cloudwatch:ListMetrics",
      "cloudwatch:GetMetricData",
      "cloudwatch:DescribeAlarms",
      "cloudwatch:DescribeAlarmsForMetric",
      "cloudwatch:DescribeAlarmHistory",
    ]
    resources = ["*"]
  }

  statement {
    sid = "ReadCloudWatchLogs"
    actions = [
      "logs:DescribeLogGroups",
      "logs:GetLogGroupFields",
      "logs:StartQuery",
      "logs:StopQuery",
      "logs:GetQueryResults",
      "logs:GetLogEvents",
    ]
    resources = ["*"]
  }

  # Grafana 화면의 선택 목록(리전, 자원 이름)을 채운다.
  statement {
    sid       = "ReadResourceNames"
    actions   = ["tag:GetResources", "ec2:DescribeRegions"]
    resources = ["*"]
  }
}

resource "aws_iam_role" "grafana" {
  name               = "${var.project}-grafana"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_trust.json
}

resource "aws_iam_role_policy" "grafana" {
  name   = "read-cloudwatch"
  role   = aws_iam_role.grafana.id
  policy = data.aws_iam_policy_document.grafana_cloudwatch.json
}

# 서비스 어카운트 monitoring/kps-grafana 는 kube-prometheus-stack(릴리스 이름 kps)의 Grafana 다.
# 연결 후에 만들어진 파드만 자격 증명을 받는다. 이미 떠 있는 Grafana 파드는 재시작해야 한다.
resource "aws_eks_pod_identity_association" "grafana" {
  cluster_name    = local.cluster_name
  namespace       = "monitoring"
  service_account = "kps-grafana"
  role_arn        = aws_iam_role.grafana.arn
}
