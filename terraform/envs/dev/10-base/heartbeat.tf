# Alertmanager 중단 감지. 클러스터 안 경보는 모두 Alertmanager 를 거쳐서, 그것이 멈추면 아무 경보도 오지 않는다.
# Alertmanager 가 늘 울리는 Watchdog 을 2분마다 이 주제에 게시하고, CloudWatch 가 게시 수를 본다. 주제에는 구독이 없다
resource "aws_sns_topic" "alertmanager_heartbeat" {
  name = "${var.name}-alertmanager-heartbeat"
}

# 20분 동안 게시가 없으면 울린다. 클러스터를 만든 뒤 Alertmanager 가 뜰 때까지도 이 안에 들어와야 한다
resource "aws_cloudwatch_metric_alarm" "alertmanager_heartbeat" {
  alarm_name          = "${var.name}-alertmanager-heartbeat"
  alarm_description   = <<-EOT
    [긴급] 모니터링: 클러스터 경보 시스템이 20분째 조용합니다
    **영향** 매무새나 와치냥에 문제가 생겨도 Discord 알림이 오지 않습니다
    **할 일** Argo CD 에서 monitoring 의 Alertmanager, Prometheus Pod 를 확인하세요
  EOT
  namespace           = "AWS/SNS"
  metric_name         = "NumberOfMessagesPublished"
  dimensions          = { TopicName = aws_sns_topic.alertmanager_heartbeat.name }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 4
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  treat_missing_data  = "breaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]

  # 클러스터가 꺼져 있는 동안에는 울리지 않는다. eks.sh up 이 켜고 down 이 끈다
  actions_enabled = false
  lifecycle {
    ignore_changes = [actions_enabled]
  }
}
