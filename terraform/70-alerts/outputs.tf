output "alerts_topic_arn" {
  description = "Alertmanager 가 발행할 SNS 주제 (gitops/values/kube-prometheus-stack.yaml 에 같은 값이 있다)"
  value       = aws_sns_topic.alerts.arn
}

output "alerts_topic_us_east_1_arn" {
  value = aws_sns_topic.alerts_us_east_1.arn
}

output "health_check_id" {
  value = aws_route53_health_check.api.id
}
