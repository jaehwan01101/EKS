# 가용성 SLO(99.5%) 알람. 사용자에게 가장 가까운 곳(CloudFront)에서 잰다.
# CloudFront 는 입구 + ALB + 앱 오류를 모두 포함하고, 클러스터 밖이라 클러스터가 죽어도 동작한다.
#
# 요청이 적을 때는 판정하지 않는다: 요청 2건 중 1건 실패도 50% 가 되기 때문이다.
# IF(요청 수 >= 최소값, 오류율, 0) 으로 계산하고, 데이터가 없으면(요청 0) 정상으로 본다.

locals {
  cloudfront_dimensions = {
    DistributionId = local.distribution_id
    Region         = "Global"
  }
}

# 빠른 소진: 오류율 7.2% 이상이 5분 연속. 이 속도면 약 2일 만에 한 달 오류 예산을 다 쓴다.
resource "aws_cloudwatch_metric_alarm" "availability_fast_burn" {
  provider            = aws.us_east_1
  alarm_name          = "[긴급] 가용성 SLO 빠른 소진 (5xx ${local.fast_burn_threshold}% 이상 5분)"
  alarm_description   = "사용자 요청의 5xx 비율이 높다. 대응 절차: docs/runbook-alerts.md#가용성"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = local.fast_burn_threshold
  evaluation_periods  = 5
  datapoints_to_alarm = 5
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts_us_east_1.arn]
  ok_actions          = [aws_sns_topic.alerts_us_east_1.arn]

  metric_query {
    id          = "error_rate"
    expression  = "IF(requests >= 20, rate_5xx, 0)"
    label       = "5xx 비율 (%)"
    return_data = true
  }
  metric_query {
    id = "rate_5xx"
    metric {
      namespace   = "AWS/CloudFront"
      metric_name = "5xxErrorRate"
      dimensions  = local.cloudfront_dimensions
      period      = 60
      stat        = "Average"
    }
  }
  metric_query {
    id = "requests"
    metric {
      namespace   = "AWS/CloudFront"
      metric_name = "Requests"
      dimensions  = local.cloudfront_dimensions
      period      = 60
      stat        = "Sum"
    }
  }
}

# 느린 소진: 오류율 3% 이상이 1시간(5분 × 12) 연속. 큰 장애는 아니지만 계속되면 약 5일 만에 예산을 다 쓴다.
resource "aws_cloudwatch_metric_alarm" "availability_slow_burn" {
  provider            = aws.us_east_1
  alarm_name          = "[확인] 가용성 SLO 느린 소진 (5xx ${local.slow_burn_threshold}% 이상 1시간)"
  alarm_description   = "작은 오류가 계속된다. 업무 시간에 확인한다. 대응 절차: docs/runbook-alerts.md#가용성"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = local.slow_burn_threshold
  evaluation_periods  = 12
  datapoints_to_alarm = 12
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts_us_east_1.arn]
  ok_actions          = [aws_sns_topic.alerts_us_east_1.arn]

  metric_query {
    id          = "error_rate"
    expression  = "IF(requests >= 100, rate_5xx, 0)"
    label       = "5xx 비율 (%)"
    return_data = true
  }
  metric_query {
    id = "rate_5xx"
    metric {
      namespace   = "AWS/CloudFront"
      metric_name = "5xxErrorRate"
      dimensions  = local.cloudfront_dimensions
      period      = 300
      stat        = "Average"
    }
  }
  metric_query {
    id = "requests"
    metric {
      namespace   = "AWS/CloudFront"
      metric_name = "Requests"
      dimensions  = local.cloudfront_dimensions
      period      = 300
      stat        = "Sum"
    }
  }
}

# 외부 접속 시험. 요청이 0 이면 오류율도 0 이 되어 위 알람이 침묵한다. 그 빈틈을 막는다.
# AWS 의 여러 지역에서 30초마다 사용자와 같은 길(DNS → CloudFront → ALB → 앱 → DB)로 API 를 호출한다.
resource "aws_route53_health_check" "api" {
  fqdn              = var.domain_name
  type              = "HTTPS"
  port              = 443
  resource_path     = "/api/performances"
  request_interval  = 30
  failure_threshold = 3

  tags = {
    Name = "${var.project}-api"
  }
}

resource "aws_cloudwatch_metric_alarm" "external_probe" {
  provider            = aws.us_east_1
  alarm_name          = "[긴급] 외부 접속 불가 (https://${var.domain_name}/api)"
  alarm_description   = "외부에서 API 를 호출할 수 없다. 대응 절차: docs/runbook-alerts.md#외부-접속"
  namespace           = "AWS/Route53"
  metric_name         = "HealthCheckStatus"
  dimensions          = { HealthCheckId = aws_route53_health_check.api.id }
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 2
  datapoints_to_alarm = 2
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  treat_missing_data  = "breaching" # 상태 검사 지표가 끊기면 이상으로 본다
  alarm_actions       = [aws_sns_topic.alerts_us_east_1.arn]
  ok_actions          = [aws_sns_topic.alerts_us_east_1.arn]
}
