# 인프라 개발 현황

2026-12-21 16:30 KST 에 `main`(`66bf3f9`)과 클러스터에서 읽은 값입니다. 할 일은 [앞으로 할 일](roadmap.md), 정한 것과 이유는 [결정 기록](decisions.md)에 있습니다.

## 층별 상태

| 층 | 상태 | 수명 |
| --- | --- | --- |
| `terraform/bootstrap` | 적용. state 는 S3, GitHub OIDC plan, apply 역할 | 상시 |
| `terraform/envs/dev/10-base` | 적용. VPC, RDS 2대, S3 2개, ECR 5개, 비밀, Pod Identity 역할, CloudTrail, 경보, WAF(ops-api 호스트만 차단, 나머지 기록), 월 예산 275 USD | 상시 |
| `terraform/envs/dev/20-eks` | 적용. EKS 1.35, 노드그룹 3개, NAT Gateway, Access Entry | `EKS_ALWAYS_ON` 으로 12-29 00:00 KST 까지 계속 가동. 그 뒤 평일 13:40-17:30 KST |
| `terraform/envs/dev/30-platform` | 적용. LB Controller, External Secrets, ExternalDNS, Argo CD, root 앱 | 20-eks 와 같다 |
| `gitops/` | Argo CD 앱 13개 모두 `Synced`, `Healthy` | 클러스터와 같다 |

## 클러스터와 DB

| 자원 | 값 |
| --- | --- |
| 노드 `app` | 매무새. 2a, t4g.large |
| 노드 `ops` | 와치냥(OPS, Redis, LiteLLM, 가드레일). 2c, t4g.large |
| 노드 `platform` | 관측 스택과 플랫폼 도구. 2c, t4g.large |
| RDS `maemusae-service` | 매무새. 2a, db.t4g.micro |
| RDS `watchnyang-ops` | 와치냥(`watchnyang`, `litellm` DB). 2c, db.t4g.micro. `infra_incident` 마이그레이션 `0008` |
| 도메인 | 매무새 `maemusae.watchnyang.click`. `watchnyang.click` 은 와치냥 Web 시연 환경이고 등록한 IP 만 받는다 |

계속 가동 중에도 `eks.yml` 의 `sweep` 은 돌지만 `EKS_ALWAYS_ON` 이 지난 시각이 아니면 내리지 않습니다.

## 배포한 앱

| Argo CD 프로젝트 | 앱 |
| --- | --- |
| `maemusae` | `maemusae`(api, web, account-purge CronJob), `maemusae-litellm` |
| `watchnyang` | `ops`(통합 API, worker, 승인 봇, Redis, kube-bench, `ops-partitions` CronJob, 가드레일), `litellm` |
| `default` | `root`(`gitops/apps/` 를 읽는 앱) |
| `platform` | `kube-prometheus-stack`, `loki`, `alloy`, `alloy-logs`, `monitoring`, `reloader`, `argocd-admin` |

| `images.yaml` 줄 | 이미지 | 출처 |
| --- | --- | --- |
| `web` | `f3611e38…` | SERVICE-maemusae |
| `api` | `4e2b7327…` | SERVICE-maemusae `72522d2`(트레이스에서 쿼리 문자열 삭제) |
| `ops` | `3092b15d…` | OPS `bb7aa7a`(경보 이력 저장) |
| `guardrail` | `9b347cbe…` | SECURITY `91caadf`(`/v1/sanitize-logs`) |

ECR `ops-web`, `ops-web-api`(와치냥 Web)는 저장소만 있고 배포 줄이 없습니다.

## 관측과 경보

- Prometheus 경보 규칙 16개(`gitops/monitoring/alert-rules.yaml`). 매무새 7개, 보안 2개, 외부 2개, OPS 5개입니다.
- Alertmanager 는 Discord 로 보내고, OPS 가 분석하는 5개는 통합 API 에 장애로 접수합니다. Discord 로 보내는 경보는 모두 `inf_alert` 에 이력으로 남깁니다.
- 매무새 api 의 로그, 트레이스, 지표는 OTLP 로 통합 API 에 갑니다. 통합 API 가 로그와 트레이스를 가드레일로 가려 `inf_telemetry` 에 쓰고, 지표는 Prometheus OTLP 수신기로 넘깁니다(`job="maemusae-api"`). Loki 로그는 지금처럼 Alloy 가 보냅니다.
- CloudWatch 경보는 RDS, Alertmanager 생존 신호(`heartbeat.tf`), 클러스터 밖 점검(`probe.tf`)이 있습니다. alerts 주제는 메일과 Discord 경보 Lambda 로 갑니다.
- Grafana 대시보드는 직접 만든 5개(`감시 대상 상태`, `와치냥 파이프라인`, `보안`, `OTLP 이전 비교 (임시)`, `공통 기반 (AWS)`)와 kube-prometheus-stack 기본 대시보드입니다. 감시 대상은 `service` 변수로 고르고, 보안팀 시나리오 도구가 보내는 `external` 도 실제 대상으로 셉니다.
- ALB 는 `watchnyang-edge` 하나입니다. 매무새와 ops-api 가 IngressGroup `watchnyang-edge` 로 같이 씁니다.
- WAF(ACL `watchnyang-edge`)는 그 ALB 에 붙어 ops-api 호스트만 등록한 IP 와 요청 수로 막고, 매무새 규칙은 기록만 합니다(#105).

## 접근

| 누구 | 방법 | 범위 |
| --- | --- | --- |
| 인프라 운영자, GitHub Actions apply 역할 | Access Entry, `AmazonEKSClusterAdminPolicy` | 클러스터 전체 |
| 풀스택 `fullstack-soyoung` | Access Entry, 그룹 `watchnyang-port-forward` | `watchnyang/ops-api` 포트포워딩만 |
| 와치냥 Web(풀스택 토큰) | 통합 API `GET /api/v1/incidents`, `/incidents/{id}`, `/incidents/{id}/metrics`, `/reports/daily/{day}` | 읽기만 |
| 사람이 Argo CD, Grafana, RDS 에 | `eks.sh connect` 포트포워딩 | 밖으로 열린 주소 없음 |

컨트롤 플레인 공개 엔드포인트는 허용한 IP 에서만 받습니다.

## 열린 작업

열린 PR 은 없습니다.

| 번호 | 종류 | 내용 | 상태 |
| --- | --- | --- | --- |
| issue #2 | 이슈 | Terraform apply 역할 권한 줄이기 | 보안팀 합의 완료, 구현 전 |
| issue #4 | 이슈 | AWS Config, Security Hub 도입 여부 | 보안팀 결정 대기 |
| issue #82 | 이슈 | Trivy, gitleaks 결과를 S3 로 올리는 CI | 구현 전 |

`INF-20261221-001` 은 장애 통계 저장을 확인하려고 2026-12-21 15:52 KST 에 낸 가상 장애입니다. 장애 목록과 그날 일일 보고에 남아 있습니다.

## 이 표를 다시 만드는 명령

```sh
AWS_PROFILE=watchnyang kubectl -n argocd get applications \
	-o custom-columns=APP:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status
AWS_PROFILE=watchnyang kubectl get nodes -L role
AWS_PROFILE=watchnyang aws rds describe-db-instances --region ap-northeast-2 \
	--query 'DBInstances[].[DBInstanceIdentifier,DBInstanceStatus,AvailabilityZone]' --output text
grep -c 'alert:' gitops/monitoring/alert-rules.yaml
gh pr list --state open
gh issue list --state open
```
