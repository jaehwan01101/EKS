variable "project" {
  type = string
}

variable "region" {
  type = string
}

variable "domain_name" {
  type = string
}

variable "state_bucket" {
  type = string
}

# Slack 연결 값. common.tfvars 에 넣는다 (Git 에 올리지 않는 파일).
variable "slack_team_id" {
  type        = string
  description = "Slack 워크스페이스 ID (T 로 시작). Amazon Q Developer in chat applications 콘솔에서 워크스페이스 승인 후 확인"
}

variable "slack_channel_id" {
  type        = string
  description = "알림 받을 Slack 채널 ID (C 로 시작)"
}

# SLO: 가용성 99.5% → 오류 예산 0.5%. 소진 속도 14.4배(빠름), 6배(느림)는 Google SRE Workbook 의 표준값이다.
variable "availability_slo_error_budget_percent" {
  type    = number
  default = 0.5
}
