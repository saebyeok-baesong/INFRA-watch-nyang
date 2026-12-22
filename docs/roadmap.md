# 앞으로 할 일

2026-12-21 기준입니다. 위에 있을수록 먼저 합니다. 끝낸 항목은 지우고, 그 결정은 [결정 기록](decisions.md)에 남깁니다. 지금 상태는 [개발 현황](status.md)에 있습니다.

## 1. OTLP 로 옮기기 마무리

SPEC `contracts/service-otlp.md` "옮기는 순서" 의 1 은 끝났습니다. 매무새 api 가 트레이스와 지표를 보내고, 통합 API 가 DB 에 쓰고, 지표는 Prometheus 로 넘어갑니다.

| 순서 | 할 일 | 막힌 곳 |
| --- | --- | --- |
| 2 | 통합 API 가 가드레일 `POST /v1/sanitize-logs`(`fast`)로 가린 뒤 저장하게 한다. ① 이 주소가 든 가드레일 이미지와 가드레일을 부르는 OPS 이미지를 `images.yaml` 에 넣는다 ② 둘 다 뜬 뒤 `ops-config` 에 `GUARDRAIL_URL` 을 넣는다. 먼저 넣으면 트레이스 저장이 503 으로 멈춘다 ③ 트레이스가 저장되는지 보고 `gitops/maemusae/templates/config.yaml` 의 `OTEL_LOGS_EXPORTER` 를 `otlp` 로 바꾼다 | 가드레일 이미지 빌드(보안팀) |
| 3 | OTLP 지표의 5xx 비율이 1분 요약과 일주일 동안 맞으면 `MaemusaeHighErrorRate` 식을 `http_server_request_duration_seconds_count{job="maemusae-api"}` 로 옮기고, 1분 요약 지표와 `MaemusaeSummaryMissing` 경보를 함께 지운다 | 값 비교. 2026-12-21 부터 센다 |
| 4 | OTLP 로그가 안정되면 `ops-config` 에 `OTLP_LOGS_TO_LOKI: "true"` 를 넣고, 같은 PR 에서 `alloy-logs` 의 매무새 앱 컨테이너 수집을 끈다. Pod 이벤트 수집은 남긴다 | 2 |
| - | 트레이스는 Tempo 를 두기 전까지 DB 에만 남는다. Grafana 에서 보려면 Tempo 를 더한다 | 필요해지면 |

점검할 것:

- `ops-partitions` CronJob 이 매일 14:10 KST 에 성공하는지. 실패가 사흘 이어지면 파티션이 끝나 수신이 503 이 된다.
- `ingest_telemetry_forwarded_total{outcome!="sent"}`. Prometheus 가 다시 뜨는 동안 404 를 받은 묶음은 버려진다(2026-12-21 에 3묶음).

## 2. 계속 가동이 끝난 뒤

`EKS_ALWAYS_ON` 은 2026-12-29 00:00 KST 에 끝나고, 그 뒤 클러스터와 RDS 2대는 다시 평일 코어타임에만 켜집니다(#91). 12-29 에 내려갔는지 확인합니다. 상시 운영으로 바꾸기로 하면 아래를 함께 고칩니다.

| 바꿀 곳 | 지금 | 근거 |
| --- | --- | --- |
| 클러스터 올리고 내리기 | `eks.sh` 의 `UP_AT`, `CORE_END`, `eks.yml` cron, EventBridge 정리(`10-base/eks-sweep.tf`)가 평일 코어타임만 남긴다 | 결정 기록의 코어타임 행 |
| RDS | `eks.sh` 의 `DBS` 가 RDS 2대를 코어타임에만 켠다. 상시면 한 대에 월 약 $20.9 | 결정 기록의 RDS 대수 행 |
| NAT Gateway | 20-eks 에 있어 클러스터와 함께 지워진다. 상시면 월 약 $46.7 | 결정 기록의 NAT 행 |
| Redis | `emptyDir` 라 Pod 가 지워지면 장애 큐가 사라진다 | `gitops/ops/templates/redis.yaml` 첫 주석 |
| Alertmanager 생존 경보 | `eks.sh up` 이 켜고 `down` 이 끈다 | 결정 기록의 Watchdog 행 |
| 월 예산 경보 | 275 USD | #21 |

클러스터가 코어타임에만 뜨면 밤사이 OTLP 텔레메트리와 장애 통계는 비고, 장애 통계 API 는 그 구간을 "데이터 없음" 으로 돌려줍니다.

## 3. 보안과 권한

| 항목 | 할 일 | 막힌 곳 |
| --- | --- | --- |
| issue #2 | apply 역할을 스케줄 job 용과 사람 승인용으로 나누고, Action 목록, 이름과 태그 조건, permission boundary 를 건다 | 보안팀 합의는 끝났다. 구현 전이다 |
| issue #82 | OPS, INFRA 에 Trivy, gitleaks 워크플로를 넣고 결과를 S3 `security-scans/` 에 올린다 | SPEC `contracts/security-scan-upload.md` 를 지금 구조에 먼저 맞춘다 |
| issue #4 | AWS Config, Security Hub 도입 여부 | 보안팀 결정 |
| WAF | 기록만 하는 규칙의 로그에서 정상 요청이 걸리는 규칙을 찾아 예외를 두고 차단으로 바꾼다(#105, SERVICE #26) | 로그 쌓이기 |
| Discord 승인 역할 | 풀스택, 인프라, 보안팀으로 시작했다. 승인자를 좁힌다 | OPS 설정만 바꾼다 |

## 4. 서비스

| 항목 | 할 일 |
| --- | --- |
| 와치냥 Web | ECR `ops-web` 은 있다. SERVICE-watch-nyang 이 이미지를 올리면 `gitops/apps/images.yaml` 에 줄을 더하고 `watchnyang.click` 에 연결한다. 웹은 풀스택 토큰으로 통합 API 읽기 주소 4개를 쓴다 |
| 텔레메트리 읽기 | 장애 상세 화면에 관련 트레이스나 로그를 보여 주려면 OPS 에 `inf_telemetry` 읽기 API 가 필요하다. SPEC 계약부터 정한다 |
| image-PR App | 저장소 변수 `IMAGE_PR_APP_BOT` 은 `watchnyang-image-pr[bot]` 인데 그 App 이 연 PR 이 아직 없다. 이미지 PR 은 지금 사람이 연다. App 이 동작하는지 확인하고 README "GitHub 설정 체크리스트"의 체크를 맞춘다 |

## 5. 문서

| 항목 | 할 일 |
| --- | --- |
| `.claude/skills/verify-watchnyang/STATUS.md` | 2026-12-03 기록이다. 현황은 이 디렉터리의 `status.md` 로 옮겼으니 지우거나 링크로 바꾼다 |
| 클러스터 이름 | `maemusae` 는 서비스 이름이자 모든 자원의 접두사다(비밀, RDS, state 버킷, 도메인). 팀 이름(새벽배송)과 헷갈린다는 의견이 있었다. 이름을 바꾸면 RDS 와 state 버킷을 다시 만들어야 해서, 바꾸지 않고 README 에 뜻을 적는 쪽을 제안한다 |
