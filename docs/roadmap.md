# 앞으로 할 일

2026-12-16 기준입니다. 위에 있을수록 먼저 합니다. 끝낸 항목은 지우고, 그 결정은 [결정 기록](decisions.md)에 남깁니다. 지금 상태는 [개발 현황](status.md)에 있습니다.

## 1. 진행 중인 것 끝내기

### 풀스택 장애 조회 토큰

풀스택이 Postman 으로 배포된 통합 API 의 장애 조회를 시험합니다. 포트포워딩 권한(#88)은 끝났습니다. 아래 순서를 지킵니다.

1. Secrets Manager `watchnyang/ops` 에 `FULLSTACK_TOKEN` 키를 더합니다. 기존 키는 그대로 둡니다.
2. #89 를 초안에서 풀고 병합합니다. 1 보다 먼저 병합하면 ExternalSecret `ops-api` 동기화가 멈춥니다.
3. OPS #27 을 병합하고 이미지를 배포합니다.
4. 토큰 값을 풀스택에 비밀 공유 경로로 전달합니다.

완료 기준은 풀스택 계정으로 `GET /api/v1/incidents/{id}` 가 200 이고, 같은 토큰으로 알림 접수가 401 인 것입니다.

### 매무새 이벤트를 통합 API 로 직접 보내기

SPEC #12(ADR 0006)는 병합됐습니다. 남은 순서는 OPS #26 배포, 비밀 `watchnyang/maemusae-ingest-token` 값 넣기, #86 병합입니다. #86 이 병합되면 매무새 api 가 통합 API 를 직접 부르고, `ops-api` NetworkPolicy 가 `maemusae` 네임스페이스의 api 를 받습니다. 매무새가 전송 코드를 배포하기 전까지 예외 급증, 5xx 비율 경보는 울리지 않습니다.

## 2. 확인이 필요한 일정: 24시간 운영

#63 의 Why 에 "24시간 운영(12/21) 전에 필요하다"고 적혀 있습니다. 그 밖의 계획 문서는 레포에 없습니다. 날짜와 범위를 팀과 확인합니다. 상시로 바꾸면 아래를 함께 고칩니다.

| 바꿀 곳 | 지금 | 근거 |
| --- | --- | --- |
| 클러스터 올리고 내리기 | `eks.sh` 의 `UP_AT`, `CORE_END`, `eks.yml` cron, EventBridge 정리(`10-base/eks-sweep.tf`)가 평일 코어타임만 남긴다 | 결정 기록의 코어타임 행 |
| RDS | `eks.sh` 의 `DBS` 가 RDS 2대를 코어타임에만 켠다. 상시면 한 대에 월 약 $20.9 | 결정 기록의 RDS 대수 행 |
| NAT Gateway | 20-eks 에 있어 클러스터와 함께 지워진다. 상시면 월 약 $46.7 | 결정 기록의 NAT 행 |
| Redis | `emptyDir` 라 Pod 가 지워지면 장애 큐가 사라진다 | `gitops/ops/templates/redis.yaml` 첫 주석 |
| Alertmanager 생존 경보 | `eks.sh up` 이 켜고 `down` 이 끈다 | 결정 기록의 Watchdog 행 |
| 월 예산 경보 | 275 USD | #21 |

## 3. 보안과 권한

| 항목 | 할 일 | 막힌 곳 |
| --- | --- | --- |
| issue #2 | apply 역할을 스케줄 job 용과 사람 승인용으로 나누고, Action 목록, 이름과 태그 조건, permission boundary 를 건다 | 보안팀 합의는 끝났다. 구현 전이다 |
| issue #82 | OPS, INFRA 에 Trivy, gitleaks 워크플로를 넣고 결과를 S3 `security-scans/` 에 올린다 | SPEC `contracts/security-scan-upload.md` 를 지금 구조에 먼저 맞춘다 |
| issue #4 | AWS Config, Security Hub 도입 여부 | 보안팀 결정 |
| Discord 승인 역할 | 풀스택, 인프라, 보안팀으로 시작했다. 승인자를 좁힌다 | OPS 설정만 바꾼다 |

## 4. 서비스

| 항목 | 할 일 |
| --- | --- |
| 와치냥 Web | ECR `ops-web` 은 있다. SERVICE-watch-nyang 이 이미지를 올리면 `gitops/apps/images.yaml` 에 줄을 더하고 `watchnyang.click` 에 연결한다 |
| image-PR App | 저장소 변수 `IMAGE_PR_APP_BOT` 은 `watchnyang-image-pr[bot]` 인데 그 App 이 연 PR 이 아직 없다. App 이 동작하는지 확인하고 README "GitHub 설정 체크리스트"의 체크를 맞춘다 |

## 5. 문서

| 항목 | 할 일 |
| --- | --- |
| `.claude/skills/verify-watchnyang/STATUS.md` | 2026-12-03 기록이다. 현황은 이 디렉터리의 `status.md` 로 옮겼으니 지우거나 링크로 바꾼다 |
| 클러스터 이름 | `maemusae` 는 서비스 이름이자 모든 자원의 접두사다(비밀, RDS, state 버킷, 도메인). 팀 이름(새벽배송)과 헷갈린다는 의견이 있었다. 이름을 바꾸면 RDS 와 state 버킷을 다시 만들어야 해서, 바꾸지 않고 README 에 뜻을 적는 쪽을 제안한다 |
