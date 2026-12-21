# 인프라 개발 현황

2026-12-16 15:00 KST 에 `main`(`6066fa0`)과 클러스터에서 읽은 값입니다. 할 일은 [앞으로 할 일](roadmap.md), 정한 것과 이유는 [결정 기록](decisions.md)에 있습니다.

## 층별 상태

| 층 | 상태 | 수명 |
| --- | --- | --- |
| `terraform/bootstrap` | 적용. state 는 S3, GitHub OIDC plan, apply 역할 | 상시 |
| `terraform/envs/dev/10-base` | 적용. VPC, RDS 2대, S3 2개, ECR 5개, 비밀, Pod Identity 역할, CloudTrail, 경보, 월 예산 275 USD | 상시 |
| `terraform/envs/dev/20-eks` | 적용. EKS 1.35, 노드그룹 3개, NAT Gateway, Access Entry | 평일 13:40-17:30 KST |
| `terraform/envs/dev/30-platform` | 적용. LB Controller, External Secrets, ExternalDNS, Argo CD, root 앱 | 평일 13:40-17:30 KST |
| `gitops/` | Argo CD 앱 13개 모두 `Synced`, `Healthy` | 클러스터와 같다 |

## 클러스터와 DB

| 자원 | 값 |
| --- | --- |
| 노드 `app` | 매무새. 2a, t4g.large |
| 노드 `ops` | 와치냥(OPS, Redis, LiteLLM, 가드레일). 2c, t4g.large |
| 노드 `platform` | 관측 스택과 플랫폼 도구. 2c, t4g.large |
| RDS `maemusae-service` | 매무새. 2a, db.t4g.micro |
| RDS `watchnyang-ops` | 와치냥(`watchnyang`, `litellm` DB). 2c, db.t4g.micro |
| 도메인 | 매무새 `maemusae.watchnyang.click`. `watchnyang.click` 은 와치냥 Web 자리로 비어 있다 |

`eks.sh` 가 평일마다 클러스터와 RDS 2대를 올리고 내립니다. EventBridge 가 08:30, 13:30 UTC 에 정리를 부릅니다.

## 배포한 앱

| Argo CD 프로젝트 | 앱 |
| --- | --- |
| `maemusae` | `maemusae`(api, web, account-purge CronJob), `maemusae-litellm` |
| `watchnyang` | `ops`(통합 API, worker, 승인 봇, Redis, kube-bench, 가드레일), `litellm` |
| `default` | `root`(`gitops/apps/` 를 읽는 앱) |
| `platform` | `kube-prometheus-stack`, `loki`, `alloy`, `alloy-logs`, `monitoring`, `traefik`, `reloader`, `argocd-admin` |

`gitops/apps/images.yaml` 에는 `web`, `api`, `ops`, `guardrail` 이미지가 있습니다. ECR `ops-web`(와치냥 Web)은 저장소만 있고 배포 줄이 없습니다.

## 관측과 경보

- Prometheus 경보 규칙 11개(`gitops/monitoring/alert-rules.yaml`). 매무새 6개, OPS 5개입니다.
- Alertmanager 는 Discord 로 보내고, OPS 가 분석하는 5개는 통합 API 로도 보냅니다.
- CloudWatch 경보는 RDS, Alertmanager 생존 신호(`heartbeat.tf`), 클러스터 밖 점검(`probe.tf`)이 있습니다. alerts 주제는 메일과 Discord 경보 Lambda 로 갑니다.
- Grafana 대시보드는 직접 만든 2개(`와치냥 OPS (장애 처리 시간)`, `매무새 AWS (RDS, 점검)`)와 kube-prometheus-stack 기본 25개입니다.

## 접근

| 누구 | 방법 | 범위 |
| --- | --- | --- |
| 인프라 운영자, GitHub Actions apply 역할 | Access Entry, `AmazonEKSClusterAdminPolicy` | 클러스터 전체 |
| 풀스택 `fullstack-soyoung` | Access Entry, 그룹 `watchnyang-port-forward` | `watchnyang/ops-api` 포트포워딩만 |
| 사람이 Argo CD, Grafana, RDS 에 | `eks.sh connect` 포트포워딩 | 밖으로 열린 주소 없음 |

컨트롤 플레인 공개 엔드포인트는 허용한 IP 2개에서만 받습니다.

## 열린 작업

| 번호 | 종류 | 내용 | 상태 |
| --- | --- | --- | --- |
| #86 | PR | 매무새 예외, 5xx 경보를 통합 API 지표로 바꾸고 보안 경보를 더한다 | 초안. OPS #26(초안)과 비밀 값이 먼저 |
| #89 | PR | 풀스택 장애 조회 토큰을 통합 API 에 넣는다 | 초안. Secrets Manager 값이 먼저 |
| issue #2 | 이슈 | Terraform apply 역할 권한 줄이기 | 보안팀 합의 완료, 구현 전 |
| issue #4 | 이슈 | AWS Config, Security Hub 도입 여부 | 보안팀 결정 대기 |
| issue #82 | 이슈 | Trivy, gitleaks 결과를 S3 로 올리는 CI | 구현 전 |

## 이 표를 다시 만드는 명령

```sh
AWS_PROFILE=watchnyang kubectl -n argocd get applications \
	-o custom-columns=APP:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status
AWS_PROFILE=watchnyang kubectl get nodes -L role
AWS_PROFILE=watchnyang aws rds describe-db-instances --region ap-northeast-2 \
	--query 'DBInstances[].[DBInstanceIdentifier,DBInstanceStatus,AvailabilityZone]' --output text
gh pr list --state open
gh issue list --state open
```
