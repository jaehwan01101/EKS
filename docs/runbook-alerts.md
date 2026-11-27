# 알람 대응 절차서

알람은 모두 Slack `#alerts` 채널로 온다. 알람 이름 앞의 `[긴급]`은 바로 대응, `[확인]`은 업무 시간에 확인한다.

## SLO (서비스의 약속)

| | | |
|---|---|---|
| **약속** | **SLO** | **알람** |
| 가용성 | 요청의 99.5% 가 5xx 가 아님 (30일) | 가용성 빠른 소진, 느린 소진, 외부 접속 불가 |
| 지연 | 예약 요청의 95% 가 1초 이내 | ReservationLatencySLOBreach |
| 정확성 | 같은 좌석 중복 예약 0건 | DuplicateReservationBlocked |

## 공통 첫 단계

1. Grafana 대시보드 "예약 서비스: ALB · 앱 · 쿠버네티스"를 연다. 시간 범위를 알람 시각 앞뒤 30분으로 맞춘다.
2. 맨 위부터 본다: ALB 오류 → 앱 5xx → 앱 로그 → 쿠버네티스 이벤트.
3. 최근 배포가 있었는지 본다: `kubectl argo rollouts get rollout reservation -n reservation`

## 가용성

**알람:** `[긴급] 가용성 SLO 빠른 소진`, `[확인] 가용성 SLO 느린 소진` (CloudWatch, CloudFront 5xx 비율)

| | | |
|---|---|---|
| **대시보드에서 본 것** | **뜻** | **조치** |
| ALB 가 만든 503 이 많고 앱 5xx 는 0 | ALB 가 보낼 정상 파드가 없다 (배포 전환, 파드 전부 비정상) | 쿠버네티스 이벤트에서 파드 종료, 헬스체크 실패를 본다. 배포 중이면 되돌린다: `kubectl argo rollouts undo reservation -n reservation` |
| 앱 5xx 가 많다 | 앱 오류 | 앱 로그 ERROR 패널에서 예외를 본다. 새 버전 이후 시작되었으면 되돌린다 |
| 앱 로그에 DB 연결 오류 | DB 장애 또는 연결 고갈 | RDS 상태(AWS 콘솔)와 커넥션 풀 지표를 본다 |
| ALB 와 앱 모두 정상인데 알람 | CloudFront 또는 S3(정적 파일) 문제 | CloudFront 콘솔의 오류 지표를 본다 |

## 외부 접속

**알람:** `[긴급] 외부 접속 불가` (Route 53 상태 검사, `https://<도메인>/api/performances`)

1. PC 에서 직접 호출한다: `curl.exe -s -o NUL -w "%{http_code}" https://jhcloudtest.store/api/performances`
2. 결과로 범위를 좁힌다.

| | | |
|---|---|---|
| **결과** | **뜻** | **확인할 곳** |
| 연결 실패, DNS 오류 | 도메인, 인증서, CloudFront | Route 53 레코드, ACM 인증서 만료 |
| 502, 503, 504 | ALB 또는 그 뒤 | 가용성 절차와 같다. `origin.<도메인>` 레코드가 현재 ALB 를 가리키는지 본다 (복원 후 흔한 원인) |
| 403 | 원본 검증 헤더 불일치 | `origin-verify` 시크릿과 CloudFront 헤더 값 |
| 200 | 일시적 문제였다 | 상태 검사 지표의 실패 시간대를 기록한다 |

## 지연

**알람:** `ReservationLatencySLOBreach` (Prometheus, 예약 POST p95 > 1초, 5분)

| | | |
|---|---|---|
| **확인** | **뜻** | **조치** |
| 요청 수가 평소보다 크게 늘었다 | 몰림 (12시, 17시) | 파드 CPU, DB 커넥션 풀 대기를 본다. 파드 수를 늘린다 |
| 요청 수는 평소와 같다 | DB 가 느리다 | RDS CPU, 잠금 대기를 본다. 특정 좌석에 요청이 몰리면 행 잠금 대기가 길어진다 |
| 새 버전 이후 시작 | 코드 변경 | 되돌린다 |

## 정확성

**알람:** `DuplicateReservationBlocked` (Prometheus, DB 고유 제약이 중복 예약을 막음)

- 사용자 영향: 없다. 요청은 409 로 안전하게 실패했다. 하지만 **앱의 좌석 잠금을 통과한 요청이 있다**는 뜻이다.
- 조치:
  1. Grafana Explore 에서 Loki 로 검색한다: `{app="reservation"} | json | action="reservation.duplicate_blocked"`
  2. 그 좌석 ID 로 같은 시각의 `reservation.created` 로그를 찾는다.
  3. 잠금 쿼리(`findByIdForUpdate`)와 트랜잭션 경계를 조사한다. 수정 전까지 같은 상황이 반복되는지 지켜본다.

## 알람이 오지 않을 때 (알림 경로 점검)

| | |
|---|---|
| **확인** | **방법** |
| CloudWatch 알람 상태 | AWS 콘솔 us-east-1 → CloudWatch → 경보 |
| Alertmanager | Alertmanager 화면(포트 포워딩 9093)에서 알람이 보이는지 |
| SNS → Slack | SNS 주제의 전송 실패 지표, Chatbot 콘솔 로그(CloudWatch Logs, us-east-1) |
