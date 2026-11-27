# 알림 경로는 하나다: 알람 → SNS → Amazon Q Developer in chat applications(구 AWS Chatbot) → Slack.
# Slack 웹훅 같은 비밀값을 어디에도 두지 않는다. Slack 연결은 AWS 콘솔의 워크스페이스 승인(OAuth)으로 한다.

# us-east-1: CloudFront, Route 53 알람용
resource "aws_sns_topic" "alerts_us_east_1" {
  provider = aws.us_east_1
  name     = "${var.project}-alerts"
}

# 서울: 클러스터 안의 알람(Alertmanager)용
resource "aws_sns_topic" "alerts" {
  name = "${var.project}-alerts"
}

# Chatbot 이 맡는 역할. 알림 표시에 필요한 CloudWatch 읽기만 준다.
data "aws_iam_policy_document" "chatbot_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["chatbot.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "chatbot" {
  name               = "${var.project}-chatbot"
  assume_role_policy = data.aws_iam_policy_document.chatbot_trust.json
}

resource "aws_iam_role_policy_attachment" "chatbot_cloudwatch_read" {
  role       = aws_iam_role.chatbot.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchReadOnlyAccess"
}

resource "aws_chatbot_slack_channel_configuration" "alerts" {
  # Chatbot 설정 API 는 4개 리전(us-east-2, us-west-2, ap-southeast-1, eu-west-1)에만 있다.
  # 설정 위치일 뿐이고, 아래 두 리전의 SNS 주제를 모두 받는다.
  region             = "us-west-2"
  configuration_name = "${var.project}-alerts"
  iam_role_arn       = aws_iam_role.chatbot.arn
  slack_team_id      = var.slack_team_id
  slack_channel_id   = var.slack_channel_id
  sns_topic_arns     = [aws_sns_topic.alerts_us_east_1.arn, aws_sns_topic.alerts.arn]
  # Slack 에서 이 채널 사용자가 할 수 있는 일의 상한. 읽기만 허용한다 (기본값은 관리자 권한).
  guardrail_policy_arns = ["arn:aws:iam::aws:policy/CloudWatchReadOnlyAccess"]
  logging_level         = "ERROR"
}
