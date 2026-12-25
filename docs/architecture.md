# 아키텍처와 Terraform 대응

기준 문서는 인프라 리드가 정리한 `EKS_Terraform_리소스정리.md`(이하 자원 정리 문서)입니다. 리전은 ap-northeast-2, VPC 는 하나입니다. Terraform 은 늘 켜 두는 `10-base` 와 코어타임에만 띄우는 `20-eks`, `30-platform` 으로 나뉩니다. 층마다 state 가 따로라서 `eks.sh down` 이 두 코어타임 층을 지워도 `10-base` 의 데이터는 남습니다.

```
terraform/
├── bootstrap/            state 버킷, GitHub OIDC 공급자, plan/apply 역할
├── modules/
│   ├── network/          VPC, 퍼블릭/노드/DB 서브넷, IGW, 라우팅 테이블, S3 endpoint, NAT 용 EIP, 노드/RDS 보안 그룹
│   ├── rds/              RDS 1대와 그 경보, IAM DB 인증 (10-base 가 for_each 로 2번 부른다, AZ 는 변수)
│   ├── eks/              클러스터, 노드그룹, 애드온, Access Entry
│   ├── pod-identity/     컴포넌트별 IAM 역할
│   └── platform/         Helm 릴리스 (LB Controller, External Secrets, ExternalDNS, Argo CD, root 앱)
├── envs/dev/
│   ├── 10-base/          상시
│   ├── 20-eks/           코어타임: NAT Gateway, eks 모듈, Pod Identity 연결
│   └── 30-platform/      코어타임: platform 모듈
├── lambda/discord-alerts/  alerts 주제를 Discord 로 보내는 Lambda 코드와 자체 검사 (10-base 가 묶어 올린다)
└── sql/                  ops 인스턴스의 DB 와 IAM 인증 역할. 사람이 한 번 실행한다
```

## 문서 항목별 위치

| 문서 항목 | 층 | 파일과 리소스 |
| --- | --- | --- |
| §2.1 VPC (DNS hostnames/support) | 10-base | `modules/network/main.tf` `aws_vpc.this` |
| §2.1 Public subnet 2a, 2c, 태그 `elb=1` | 10-base | `aws_subnet.public` (변수 `public_subnets`). 2c 는 NAT 와 앞으로 만들 ALB 용이다 |
| §2.1 Private subnet 2a, 2c, 태그 `internal-elb=1` | 10-base | `aws_subnet.private` (변수 `private_subnets`) |
| 문서에 없음. DB 서브넷 2a, 2c | 10-base | `aws_subnet.db` (변수 `db_subnets`) |
| 문서에 없음. DB 라우팅 테이블 (local 경로만) | 10-base | `aws_route_table.db`, `aws_route_table_association.db` |
| §2.1 Internet Gateway | 10-base | `aws_internet_gateway.this` |
| §2.1 NAT Gateway | 20-eks | `envs/dev/20-eks/main.tf` `aws_nat_gateway.this` |
| §2.1 NAT 용 EIP | 10-base | `modules/network/main.tf` `aws_eip.nat` |
| §2.1 Route Table public (`0.0.0.0/0 → IGW`) | 10-base | `aws_route_table.public` |
| §2.1 Route Table private (2a, 2c 공용) | 10-base | `aws_route_table.private`, `aws_route_table_association.private` |
| §2.1 private 기본 경로 `0.0.0.0/0 → NAT` | 20-eks | `aws_route.private_nat` |
| §2.1 S3 Gateway Endpoint (private 라우팅 테이블) | 10-base | `aws_vpc_endpoint.s3` |
| §2.3 EKS cluster SG | 20-eks | EKS 가 클러스터를 만들 때 자동으로 만든다 |
| §2.3 EKS node SG (노드 간) | 10-base | `aws_security_group.node` 와 규칙 2개. 20-eks 가 노드에 붙인다 |
| §2.3 RDS SG (5432 from node SG) | 10-base | `aws_security_group.rds`, `aws_vpc_security_group_ingress_rule.rds_from_node` |
| §3.1 클러스터, private 2a+2c | 20-eks | `modules/eks/main.tf` `aws_eks_cluster.this` |
| §3.1 Access Entry | 20-eks | `access_config` (API 모드), `aws_eks_access_entry.admin`, `aws_eks_access_policy_association.admin`, 팀원은 `aws_eks_access_entry.rbac` (변수 `rbac_groups`, 쿠버네티스 그룹만. 권한은 gitops Role) |
| §3.1 Pod Identity 연결 | 20-eks | `envs/dev/20-eks/main.tf` `aws_eks_pod_identity_association.this` |
| §3.1 애드온 6개 | 20-eks | `aws_eks_addon.before_nodes` (vpc-cni, kube-proxy, eks-pod-identity-agent), `aws_eks_addon.after_nodes` (coredns, aws-ebs-csi-driver, metrics-server) |
| §3.2 노드그룹 platform(2c), ops(2c), app(2a), t4g.large, AL2023 ARM64, `role` 라벨과 taint | 20-eks | `aws_eks_node_group.this`, `aws_launch_template.node` (변수 `node_groups`) |
| §3.3 코어타임 생성, 삭제 순서 | - | `terraform/eks.sh`, `.github/workflows/eks.yml` |
| §4.1 LB Controller, External Secrets, ExternalDNS, Argo CD | 30-platform | `modules/platform/main.tf` `helm_release.*` |
| §4.1 Alloy | gitops | `gitops/apps/alloy-logs.yaml`(DaemonSet, Pod 로그), `gitops/apps/alloy.yaml`(Deployment 1개, Pod 이벤트, 지표, `/health/ready` 탐침). 받는 주소는 아래 "Alloy 가 보내는 곳" |
| §4.1 Loki, Prometheus, Alertmanager, Grafana, kube-state-metrics, node-exporter | gitops | `gitops/apps/loki.yaml`, `gitops/apps/kube-prometheus-stack.yaml`, `gitops/monitoring/`(Prometheus 정적 PV, Grafana 관리자 비밀, 경보 규칙, AWS 대시보드, OPS 처리 시간 대시보드). Loki, Grafana 의 IAM 역할만 10-base |
| §4.1 kube-bench | gitops | `gitops/ops/templates/kube-bench.yaml`. 매일 14:30 KST 에 ops 노드를 CIS EKS 1.8.0 기준으로 검사해 통합 API 로 보낸다 |
| §4.2 앱 네임스페이스 | gitops | `gitops/maemusae/`. 아래 "gitops 매무새 앱" |
| §4.3 incident 네임스페이스 | gitops | `gitops/ops/`. 이름은 `watchnyang` 으로 바꿨다. 아래 "gitops OPS" |
| §5.1 RDS x3, db.t4g.micro, 서브넷 그룹 하나, `manage_master_user_password` | 10-base | `envs/dev/10-base/data.tf` `module.rds` 2개 service, ops (변수 `databases`, `rds_availability_zone`), `aws_db_subnet_group.this` (DB 서브넷만). ops 안의 watchnyang, litellm DB 와 역할은 `terraform/sql/ops-db-roles.sql` |
| 문서에 없음. RDS 이벤트 알림 | 10-base | `aws_db_event_subscription.rds` → `aws_sns_topic.alerts` |
| 문서에 없음. 경보 Discord 전달 | 10-base | `aws_lambda_function.discord_alerts` (코드 `terraform/lambda/discord-alerts/main.py`), `aws_sns_topic_subscription.alerts_discord`, `aws_cloudwatch_log_group.discord_alerts`. 정책은 `iam/policies/discord-alerts.json.tftpl` |
| 문서에 없음. 클러스터 전체 장애 감지 | 10-base | `envs/dev/10-base/probe.tf`. EventBridge Scheduler 가 평일 KST 5분마다 `aws_lambda_function.coretime_probe` (코드 `terraform/lambda/coretime-probe/main.py`)를 부르고, 함수는 코어타임 창(변수 `coretime_probe`, 14:10~17:25)에만 `https://<ses_domain>/`, `/api/auth/terms` 를 열어 지표 `WatchNyang/Probe Healthy` 를 남긴다. `aws_cloudwatch_metric_alarm.coretime_probe` 가 10분 연속 실패에 `aws_sns_topic.alerts` 로 보낸다. 정책은 `iam/policies/coretime-probe*.json.tftpl`. 와치냥이 클러스터 안에 있어 클러스터가 멈추면 알리지 못하는 부분을 메운다 |
| 문서에 없음. Alertmanager 중단 감지 | 10-base | `envs/dev/10-base/heartbeat.tf`. Alertmanager 가 `Watchdog` 을 2분마다 `aws_sns_topic.alertmanager_heartbeat` 에 게시한다. 20분 동안 게시가 없으면 `aws_cloudwatch_metric_alarm.alertmanager_heartbeat` 가 `aws_sns_topic.alerts` 로 보낸다. Prometheus 가 멈춰도 `Watchdog` 이 끊겨 울린다. `eks.sh up` 이 경보를 켜고 `down` 이 끈다. 정책은 `iam/policies/alertmanager.json.tftpl`. Discord 웹훅이 깨진 것은 잡지 못한다 |
| 문서에 없음. Prometheus 데이터 볼륨 | 10-base | `aws_ebs_volume.prometheus` (변수 `prometheus_volume`). 붙이는 PV 는 gitops 예정 |
| §5.2 S3 uploads, loki 와 문서에 없는 security-scans (퍼블릭 차단, SSE, 수명 주기) | 10-base | `aws_s3_bucket.this` public, private 2개, `..._public_access_block`, `..._server_side_encryption_configuration`, `aws_s3_bucket_policy.public`, `aws_s3_bucket_lifecycle_configuration.private` (접두사표 `local.private_prefixes`). 아래 "S3 버킷" |
| §6 ECR 6개(web, api, ops, ops-web, ops-web-api, guardrail) + 수명 주기 | 10-base | `envs/dev/10-base/services.tf` `aws_ecr_repository.this`, `aws_ecr_lifecycle_policy.this` (변수 `ecr_repositories`, 보관 수 `ecr_keep_images` 30개, guardrail 만 `ecr_keep_images_overrides` 5개) |
| §6 Secrets Manager | 10-base | `aws_secretsmanager_secret.app` (`maemusae/api`, `maemusae/openai`, `maemusae/smtp`, `maemusae/discord`, `maemusae/github-rollback-app`, `maemusae/discord-alerts-webhook`, `maemusae/discord-security-webhook`, `maemusae/grafana`). DB 접속 정보는 RDS 가 만드는 마스터 비밀 2개 |
| §6 SES + DKIM 레코드 | 10-base | `aws_sesv2_email_identity.report`, `aws_route53_record.ses_dkim`. 도메인이 있을 때만 |
| §6 CloudWatch 경보 | 10-base | `modules/rds/main.tf` `aws_cloudwatch_metric_alarm.this` (DB 마다 CPU 80%, 남은 저장 공간 2GiB, 연결 수 70. db.t4g.micro 의 max_connections 가 79 라 연결 기준은 그보다 낮게 둔다), `aws_sns_topic.alerts` |
| §6 CloudTrail + S3 | 10-base | `aws_cloudtrail.this` (`s3_key_prefix = "cloudtrail"`), `aws_s3_bucket_policy.private` |
| §6 Budgets 50/70/100% | 10-base | `aws_budgets_budget.monthly` |
| §6 Route53 영역 | 10-base | 변수 `route53_zone_id`. 비어 있으면 ExternalDNS 와 DKIM 레코드를 만들지 않는다 |
| 문서에 없음. WAF 웹 ACL 과 로그 그룹(14일) | 10-base | `waf.tf` `aws_wafv2_web_acl.alb`(이름 `watchnyang-edge`, 로그 `aws-waf-logs-watchnyang-edge`). Host 가 `watchnyang.click` 이면 등록한 IP(`aws_wafv2_ip_set.web`, CI 변수 `WEB_ALLOWED_CIDRS`)만 받는다. Host 가 `ops-api.watchnyang.click` 이면 등록한 IP(`aws_wafv2_ip_set.ops_api`) 밖과 IP 마다 5분 300번 넘는 요청을 막고, 나머지는 기록만 한다. ALB 를 만들 때 Ingress annotation 으로 붙인다 |
| §7 EKS 클러스터 역할, 노드 역할 | 20-eks | `modules/eks/main.tf` `aws_iam_role.cluster`, `aws_iam_role.node` (SSM `AmazonSSMManagedInstanceCore` 포함) |
| §7 Pod Identity 역할 7개 (external-dns 는 영역이 있을 때) | 10-base | `envs/dev/10-base/iam.tf` `module.pod_identity`. 정책 문서는 `iam/policies/` |
| §7 GitHub OIDC, Terraform apply 역할 | bootstrap | `module.github_oidc`, `module.plan_role`, `module.apply_role` |
| §7 GitHub OIDC ECR push 역할 (매무새, OPS, 와치냥 Web, 가드레일) | 10-base | `aws_iam_role.ecr_push` (GitHub 저장소마다 하나, `main` 브랜치만) |
| 문서에 없음. 보안 스캔 업로드 역할 (SERVICE, OPS, INFRA) | 10-base | `aws_iam_role.scan_upload` (변수 `security_scan_repositories`). 정책은 `iam/policies/github-security-scan-upload.json.tftpl` |

## 층 사이 계약

20-eks 와 30-platform 은 `terraform_remote_state` 로 앞 층의 state 를 읽습니다. 버킷은 `maemusae-tfstate-<계정 ID>`, key 는 `dev/<층>/terraform.tfstate` 입니다.

| 10-base output | 읽는 층 | 쓰는 곳 |
| --- | --- | --- |
| `name`, `region` | 20-eks, 30-platform | 클러스터 이름, 태그, Helm values |
| `vpc_id` | 30-platform | LB Controller `vpcId` |
| `public_subnet_ids_by_az`, `nat_eip_allocation_id` | 20-eks | NAT Gateway |
| `private_route_table_id` | 20-eks | NAT 기본 경로 |
| `private_subnet_ids_by_az` | 20-eks | 컨트롤 플레인은 전부, 노드그룹은 `node_groups[*].az` 로 하나씩 |
| `node_security_group_id` | 20-eks | 모든 노드의 시작 템플릿 |
| `node_role_security_group_ids` | 20-eks | app, ops 노드그룹 시작 템플릿에만 더 붙인다. RDS 가 이 그룹에서 오는 5432 만 받는다 |
| `pod_identities` | 20-eks, 30-platform | 20-eks 는 연결을 만들고, 30-platform 은 서비스 계정 이름을 Helm values 에 넣는다 |
| `route53_zone_id` | 30-platform, `eks.sh` | ExternalDNS 영역, down 의 레코드 정리 대기 |

20-eks 는 `cluster_name`, `cluster_endpoint`, `cluster_certificate_authority_data` 를 내고 30-platform 의 Helm 공급자가 읽습니다. 나머지 10-base output(`nat_public_ip`, `ecr_repository_urls`, `ecr_push_role_arns`, `security_scan_bucket`, `security_scan_prefix`, `security_scan_role_arns`, `bucket_names`, `databases`, `prometheus_volume`, `app_secret_names`)은 gitops values 와 다른 레포 CI 설정에 옮겨 적을 값입니다.

`pod_identities` 의 namespace 와 서비스 계정 이름은 Helm values, gitops 매니페스트와의 계약입니다.

| 키 | namespace/서비스 계정 | 권한 |
| --- | --- | --- |
| `aws-load-balancer-controller` | `kube-system/aws-load-balancer-controller` | 업스트림 v3.6.3 정책 그대로 |
| `external-secrets` | `external-secrets/external-secrets` | 서비스별 비밀 읽기 역할로 바꿔 쓰기만. 비밀을 직접 읽지는 못한다(아래 "서비스별 비밀 읽기 역할") |
| `loki` | `monitoring/loki` | private 버킷 `loki/` 읽기, 쓰기, 삭제 |
| `grafana` | `monitoring/kube-prometheus-stack-grafana` | CloudWatch 지표와 알람 읽기(RDS, 클러스터 밖 점검 차트) |
| `api` | `maemusae/api` | public 버킷 전체와 private 버킷 `mms/` 읽기, 쓰기, 삭제 |
| `ebs-csi` | `kube-system/ebs-csi-controller-sa` | `AmazonEBSCSIDriverPolicy` |
| `external-dns` | `external-dns/external-dns` | `route53_zone_id` 영역의 레코드 변경. 영역 ID 가 있을 때만 만든다 |
| `ops-api` | `watchnyang/ops-api` | 통합 API. ops DB 에 `ingest_app` 으로 IAM 접속 |
| `ops-migrate` | `watchnyang/ops-migrate` | OPS migrate Job. ops DB 에 `watchnyang_owner` 로 IAM 접속 |
| `service-litellm` | `maemusae/litellm` | 매무새 LiteLLM. service DB 에 `litellm_app` 으로 IAM 접속 |
| `ops-worker` | `watchnyang/ops-worker` | ops DB 에 `worker_app` 으로 IAM 접속, private 버킷 `security-scans/` 목록과 객체 읽기 |

승인 봇(`ops-approvals`)은 통합 API 만 부르므로 AWS 역할도 DB 계정도 없습니다.

## 서비스별 비밀 읽기 역할

External Secrets 컨트롤러가 서비스마다 다른 역할로 바꿔 비밀을 읽습니다. 매무새 네임스페이스에서 와치냥의 OpenAI 키를, 와치냥에서 매무새 DB 비밀번호를 가져올 수 없게 하려는 것입니다. 어느 비밀을 어느 서비스가 읽는지는 `10-base/iam.tf` 의 `local.service_secrets` 에 적습니다. 비밀을 더하고 여기에 적지 않으면 테스트가 실패합니다.

| 역할 | 읽는 비밀 |
| --- | --- |
| `maemusae-secrets-maemusae` | `maemusae/api`, `maemusae/smtp`, `maemusae/openai`, `maemusae/litellm`, `services/maemusae/llm-key`, service DB 마스터 비밀, `watchnyang/maemusae-ingest-token` |
| `maemusae-secrets-watchnyang` | `watchnyang/*` 6개, `maemusae/discord`, `maemusae/github-rollback-app` |
| `maemusae-secrets-platform` | `maemusae/argocd`, `maemusae/grafana`, `maemusae/discord-alerts-webhook`, `maemusae/discord-security-webhook`, `watchnyang/alertmanager-token` |

모든 `SecretStore` 는 `provider.aws.role` 에 자기 서비스의 역할을 적습니다. 컨트롤러 역할은 비밀을 직접 읽지 못하므로, `role` 을 빼먹은 `SecretStore` 는 아무 비밀도 가져오지 못합니다.

## 보안 스캔 업로드

SERVICE, OPS, INFRA 의 CI 가 스캔 결과 JSON 을 `maemusae-private-<계정 ID>` 버킷의 `security-scans/` 아래에 올리고, watchnyang namespace 의 `ops-worker` 가 읽습니다. worker 는 읽은 결과를 통합 API 로 보내 저장합니다. 이 이름과 키 형식은 OPS, SPEC 과 맞춘 계약입니다.

- 객체 키는 `security-scans/<저장소>/<도구>/<YYYY-MM-DD>/<github_run_id>.json` 입니다. `<저장소>` 는 `SERVICE-maemusae`, `OPS-watch-nyang`, `INFRA-watch-nyang` 중 하나입니다.
- 저장소마다 역할 `maemusae-gha-scan-<저장소 이름 소문자>` 가 있고, 자기 `security-scans/<저장소>/*` 아래에만 `s3:PutObject` 할 수 있습니다. 다른 저장소의 결과를 덮어쓰거나 읽지 못합니다.
- trust 는 그 저장소의 `main` 브랜치 push 와 `pull_request` 입니다. fork PR 은 OIDC 토큰을 받지 못하므로 같은 저장소 브랜치의 PR 만 올릴 수 있습니다. 쓰기 권한이 있는 사람이 PR 에서 자기 저장소 접두사 아래에 결과를 꾸며 올릴 수는 있습니다. 결과만 쓰고 지우지 못하므로 받아들입니다.
- 객체는 90일 뒤 지웁니다(변수 `security_scan_retention_days`).

## S3 버킷

버킷은 둘입니다. 둘 다 SSE-S3 로 암호화하고 `force_destroy = false` 라 객체가 남아 있으면 지워지지 않습니다.

| 버킷 | 접두사 | 쓰는 곳 | 보관 |
| --- | --- | --- | --- |
| `maemusae-public-<계정 ID>` | 전체 | 공개 업로드. 누구나 `GetObject` 로 읽는다. 쓰기는 `api` 만 | 지우지 않는다 |
| `maemusae-private-<계정 ID>` | `mms/` | 매무새 문서 원본 (`mms/projects/<id>/sources/...`). `api` 가 읽어서 내려준다 | 지우지 않는다 |
| | `loki/` | Loki 청크와 인덱스 | `loki_retention_days`(14일) |
| | `cloudtrail/` | CloudTrail 로그 (`cloudtrail/AWSLogs/<계정 ID>/...`) | `cloudtrail_retention_days`(365일) |
| | `security-scans/` | 보안 스캔 결과. 위 "보안 스캔 업로드" | `security_scan_retention_days`(90일) |

public 버킷은 버킷 정책으로만 공개합니다. 버킷의 퍼블릭 차단은 `block_public_policy`, `restrict_public_buckets` 만 끄고 ACL 차단 두 개는 켜 둡니다. 소유권은 `BucketOwnerEnforced` 라 ACL 을 쓰지 않습니다. 계정 수준 S3 퍼블릭 액세스 차단이 켜져 있으면 버킷 설정보다 우선해서 정책을 넣을 수 없고 공개도 되지 않습니다. 10-base 를 적용하기 전에 계정 수준 차단의 `BlockPublicPolicy`, `RestrictPublicBuckets` 가 꺼져 있는지 확인합니다(`aws s3control get-public-access-block --account-id <계정 ID>`).

private 버킷의 Pod Identity 정책은 접두사로 나눕니다. 객체 권한은 `<접두사>/*` 에만 있고, `s3:ListBucket` 은 `s3:prefix` 조건으로 자기 접두사 목록만 볼 수 있습니다. 수명 주기 규칙은 접두사마다 하나이고, 끝나지 않은 멀티파트 업로드는 버킷 전체에서 하루 뒤 지웁니다.

Loki 는 3.4 부터 `storage_config.object_prefix` 로 모든 객체 키 앞에 접두사를 붙입니다(실험 기능, 기본 클라이언트 `use_thanos_objstore: false` 기준). gitops 의 Loki values 에서 버킷을 private 으로 두고 접두사를 `loki/` 로 줍니다. 접두사가 빠지면 Loki 가 버킷 루트에 쓰려다 IAM 에서 거부됩니다.

```yaml
storage_config:
  object_prefix: loki/
```

ECR push 역할에 이 권한을 더하지 않고 역할을 따로 둔 이유는 trust 가 달라서입니다. push 역할은 `main` 만 믿는데 스캔은 PR 에서도 돕니다. 합치면 PR 이 이미지를 push 할 수 있게 되거나, 스캔이 `main` 에서만 돕니다. INFRA 는 push 역할이 없고 plan, apply 역할은 권한이 넓어서 같은 형태의 작은 역할을 하나 둡니다.

## 설계 이유

**Pod Identity 역할은 10-base 에, 연결은 20-eks 에 있습니다.** 역할은 IAM 이라 클러스터와 상관없이 무료로 남겨 둘 수 있습니다. 매일 다시 만들지 않으니 ARN 이 그대로이고, 보안팀이 리뷰한 정책과 CloudTrail 기록이 이어집니다. 비밀 읽기 역할의 정책은 10-base 의 RDS 마스터 비밀 ARN 을 써서 같은 층에 있는 편이 단순합니다. 연결은 클러스터가 있어야 만들 수 있어서 20-eks 에 둡니다.

**노드 보안 그룹은 10-base 에 있습니다.** RDS 보안 그룹이 노드그룹 역할 그룹 ID 를 참조하는데, 클러스터와 함께 만들면 ID 가 매일 바뀝니다. 이 그룹이 자원 정리 문서 §2.3 의 EKS node SG 입니다. 노드 간 통신(자기 참조)만 받습니다. ALB 는 Pod IP 로 보내고, LB Controller 가 EKS 클러스터 보안 그룹에 ALB 보안 그룹을 허용하는 규칙을 직접 넣습니다. 20-eks 는 시작 템플릿에 이 그룹과 EKS 클러스터 보안 그룹을 함께 넣습니다. 시작 템플릿에 보안 그룹을 지정하면 EKS 가 클러스터 보안 그룹을 붙이지 않아서입니다. VPC CNI 기본 설정에서 Pod 는 노드 ENI 의 보안 그룹을 쓰므로, 노드의 Pod 가 RDS 5432 에 닿습니다. RDS 는 노드 보안 그룹이 아니라 노드그룹 역할 그룹(`<이름>-eks-node-app`, `<이름>-eks-node-ops`)에서 오는 연결만 받습니다. RDS 마다 보안 그룹이 따로라 service 는 app 노드, ops 는 ops 노드에서만 닿습니다. 서비스 쪽(app 노드의 api)이 뚫려도 ops DB(장애 이력, 보안 점검 결과, LiteLLM 키와 예산)로 가는 네트워크 경로가 없습니다. 그래서 DB 를 쓰는 Pod 는 그 DB 의 노드그룹에 `nodeSelector` 로 고정합니다. 노드 보안 그룹에는 `kubernetes.io/cluster/<이름>` 태그를 달지 않습니다. LB Controller 는 그 태그가 붙은 그룹 하나에 NLB 규칙을 넣는데, 그 자리는 EKS 클러스터 보안 그룹입니다.

**NAT Gateway 는 20-eks 에, EIP 는 10-base 에 있습니다.** [결정 기록](decisions.md)의 NAT 행을 보세요. 노드그룹은 NAT 경로가 생긴 뒤 만듭니다. 노드가 부팅하며 ECR 과 외부에서 이미지를 받아야 해서입니다. `node_subnet_ids_by_az` 를 경로 ID 를 거쳐 넘겨 노드그룹만 기다리게 하고, 컨트롤 플레인은 그동안 먼저 만들어집니다.

**두 노드그룹 모두 taint 가 있습니다.** `role=app:NoSchedule`, `role=platform:NoSchedule` 입니다. 자원 정리 문서는 "라벨/테인트 예시"로 적었지만, 노드 역할을 지키려고 taint 를 유지합니다. toleration 이 없는 Pod 는 어디에도 뜨지 못하므로 CoreDNS, EBS CSI 컨트롤러, 30-platform 의 차트 4개에 platform toleration 과 nodeSelector 를 넣습니다. gitops 로 설치할 애드온과 앱도 같은 toleration 이 필요합니다. DaemonSet(node-exporter, Alloy)은 두 taint 를 모두 견뎌야 합니다.

**노드 IMDS 홉 제한은 1 입니다.** Pod 가 노드 자격 증명을 IMDS 로 빌려 쓰지 못하게 합니다. 그래서 LB Controller 에 리전과 VPC ID 를 values 로 넘깁니다.

**RDS 는 DB 전용 서브넷에 있습니다.** DB 서브넷 2a, 2c 는 노드 서브넷과 다른 라우팅 테이블을 쓰고, 그 테이블에는 VPC 안 local 경로만 있습니다. 20-eks 가 NAT 기본 경로를 더하는 곳은 노드용 private 테이블이라 DB 서브넷에는 닿지 않습니다. RDS 는 인터넷으로 나갈 일이 없고, 보안 그룹은 그 DB 를 쓰는 노드그룹에서 오는 5432 만 받습니다. service 는 app 노드와 같은 2a(`rds_availability_zone`), ops 는 ops 노드와 같은 2c(`databases.ops.availability_zone`)에 있습니다. 이미 있는 RDS 의 AZ 를 바꿀 때는 `docs/runbooks/rds-az-move.md` 대로 먼저 옮깁니다. Terraform 만 바꾸면 인스턴스를 새로 만들려다 삭제 방지에 막힙니다.

**RDS 비밀번호는 RDS 가 관리합니다.** `manage_master_user_password = true` 라 비밀번호가 Terraform state 에 남지 않고, Secrets Manager 에 `rds!db-...` 이름으로 생깁니다. External Secrets 가 이 비밀을 읽어 앱에 넘깁니다.

**pgvector 와 pg_trgm 은 ops DB 역할 SQL 이 켭니다.** RDS PostgreSQL 은 둘 다 기본으로 담고 있어 파라미터 그룹을 바꿀 필요가 없습니다. watchnyang DB 의 소유자 `watchnyang_owner` 는 `rds_superuser` 가 아니라서, `terraform/sql/ops-db-roles.sql` 이 마스터 사용자로 `public` 스키마에 만듭니다. OPS 마이그레이션은 확장이 있다고 보고 테이블만 만듭니다.

**ExternalDNS 는 `policy=sync` 입니다.** 기본값 `upsert-only` 는 Service 를 지워도 레코드를 남깁니다. `eks.sh down` 은 Service 를 지운 뒤 ExternalDNS 소유 TXT 레코드가 영역에서 사라질 때까지 기다리고 나서 30-platform 을 지웁니다.

**ALB 경보는 미리 만들 수 없습니다.** ALB 는 매무새와 ops-api Ingress 를 보고 LB Controller 가 매일 새로 만들어서, ARN 을 Terraform 이 모릅니다. ALB 지표 경보가 필요하면 Prometheus 규칙이나 Alertmanager 로 겁니다.

## Prometheus 데이터 볼륨

클러스터를 매일 지워도 Prometheus 지표가 남도록, 10-base 가 상시 EBS 볼륨 하나를 만듭니다. gp3, 암호화, 기본 20GiB 이고 platform 노드와 같은 2c 에 둡니다(변수 `prometheus_volume`). 20GiB 기준 월 약 2달러(추정)입니다. `az` 는 20-eks `node_groups.platform.az` 와 같아야 합니다. 두 층의 mock 테스트가 같은 값(2c)을 검사해서 한쪽만 바꾸면 테스트가 실패합니다.

볼륨을 Prometheus 에 붙이는 정적 PV 와 PVC 는 gitops 에서 만듭니다. `volumeHandle` 에는 10-base output `prometheus_volume.id` 를 넣습니다.

```yaml
apiVersion: v1
kind: PersistentVolume
metadata:
  name: prometheus-data
spec:
  capacity:
    storage: 20Gi
  accessModes: [ReadWriteOnce]
  persistentVolumeReclaimPolicy: Retain
  storageClassName: ""
  csi:
    driver: ebs.csi.aws.com
    volumeHandle: <prometheus_volume.id>
    fsType: ext4
  nodeAffinity:
    required:
      nodeSelectorTerms:
        - matchExpressions:
            - key: topology.kubernetes.io/zone
              operator: In
              values: [ap-northeast-2c]
```

kube-prometheus-stack values 에서는 PVC 가 이 PV 만 잡도록 이름을 지정합니다.

```yaml
prometheus:
  prometheusSpec:
    storageSpec:
      volumeClaimTemplate:
        spec:
          storageClassName: ""
          volumeName: prometheus-data
          accessModes: [ReadWriteOnce]
          resources:
            requests:
              storage: 20Gi
```

`eks.sh down` 은 PVC 를 모두 지우지만 Retain PV 는 지워지지 않고 Released 로 남으므로 기다리지 않습니다. reclaimPolicy 가 Delete 인 PV 만 지워질 때까지 기다립니다. 볼륨은 10-base 에 있어 태그가 `Layer=base` 이고, `kubernetes.io/cluster/<이름>` 태그도 없어서 `eks.sh leftovers` 가 잔여물로 잡지 않습니다. EBS CSI 정책은 `ebs.csi.aws.com/cluster` 태그가 있는 볼륨만 지울 수 있는데 이 볼륨에는 그 태그를 달지 않습니다.

삭제 주의. EBS 볼륨에는 RDS 의 삭제 방지 같은 설정이 없습니다. `prometheus_volume.az` 를 바꾸면 볼륨을 새로 만들고, 10-base 를 destroy 하면 볼륨이 지워집니다. 둘 다 plan 에서 `aws_ebs_volume.prometheus` 가 destroy 나 replace 로 보이니 apply 전에 확인합니다. RDS 처럼 지울 때 마지막 스냅샷을 남깁니다(`final_snapshot = true`). 크기를 늘리는 것은 볼륨을 다시 만들지 않습니다.

## ops DB 역할 만들기

RDS 는 service, ops 두 대입니다. ops 인스턴스에는 DB 가 세 개 있습니다. 와치냥 데이터는 `watchnyang` 에, LiteLLM 의 키와 사용량은 `litellm` 에, 와치냥 Web 의 시연 데이터는 `watchnyang_web_demo` 에 있습니다. `watchnyang` 은 스키마 `infra_incident`(인프라 장애), `security`(보안 사건, 스캔), `langgraph` 로 나눕니다.

아래 표의 역할은 비밀번호가 없고 IAM DB 인증으로만 접속합니다. 프로그램마다 자기 역할로만 접속합니다.

| DB 역할 | `infra_incident`, `security` | `langgraph` | 접속하는 서비스 계정 | 최대 연결 |
| --- | --- | --- | --- | --- |
| `ingest_app` | 읽기, 쓰기 | 없음 | `ops-api` | 16 |
| `worker_app` | 읽기 | 읽기, 쓰기 | `ops-worker` | 12 |
| `web_app` | 읽기 | 없음 | 없음. 와치냥 Web 은 통합 API 로 읽는다 | 0 |
| `watchnyang_owner` | 소유자 | 소유자 | `ops-migrate` | 2 |

이 SQL 은 역할, 소유, CONNECT, 스키마 USAGE, 연결 상한까지 정합니다. 표의 읽기, 쓰기 권한은 테이블마다 다르므로 migrate Job 이 테이블을 만들면서 줍니다. 앱이 소유자면 권한을 스스로 되돌릴 수 있어서 소유와 앱 역할을 나눴습니다. 최대 연결은 배포 중 새 Pod 와 옛 Pod 가 함께 떠 있을 때의 값입니다. `litellm_app` 20 과 `web_demo_owner` 18 을 더해 68 입니다. `max_connections` 79 에서 관리용 예약 5를 뺀 74 를 넘지 않아야 합니다.

DB 와 역할은 Terraform 이 아니라 `terraform/sql/ops-db-roles.sql` 이 만듭니다. ops 를 처음 만든 뒤 마스터 사용자로 한 번 실행합니다. 다시 실행해도 같은 상태가 됩니다. DB 서브넷은 밖으로 나가는 경로가 없어서 클러스터가 떠 있는 코어타임에 ops 노드의 일회용 psql Pod 로 실행합니다. ops DB 는 ops 노드에서 오는 접속만 받습니다. 마스터 비밀번호는 RDS 가 관리하는 비밀에서 읽어 stdin 으로 넘겨 Pod 스펙에 남기지 않습니다.

```sh
dbs="$(terraform -chdir=terraform/envs/dev/10-base output -json databases)"
{
  aws secretsmanager get-secret-value --secret-id "$(jq -r .ops.master_secret_arn <<<"$dbs")" --query SecretString --output text | jq -r .password
  cat terraform/sql/ops-db-roles.sql
} | kubectl run ops-db-roles --rm -i --restart=Never --image=postgres:17 \
  --overrides='{"apiVersion":"v1","spec":{"nodeSelector":{"role":"ops"},"tolerations":[{"key":"role","operator":"Equal","value":"ops","effect":"NoSchedule"}]}}' \
  --env PGHOST="$(jq -r .ops.address <<<"$dbs")" --env PGUSER=maemusae --env PGDATABASE=ops --env PGSSLMODE=require \
  -- sh -c 'read -r PGPASSWORD && export PGPASSWORD && exec psql'
```

OPS 앱은 접속할 때마다 IAM 인증 토큰을 새로 만들어 비밀번호 자리에 넣습니다. 토큰은 15분만 유효해서 커넥션 풀의 새 연결마다 만듭니다. 연결은 `sslmode=require` 여야 합니다.

```python
token = boto3.client("rds").generate_db_auth_token(DBHostname=host, Port=5432, DBUsername="worker_app")
psycopg.connect(host=host, dbname="watchnyang", user="worker_app", password=token, sslmode="require")
```

### 와치냥 Web 시연 DB 만들기

와치냥 Web 은 `watchnyang_web_demo` DB 에 `web_demo_owner` 로 접속합니다. 웹 코드가 IAM 토큰을 만들지 않아서 이 역할만 비밀번호를 씁니다. 비밀번호는 `watchnyang/web-demo` 비밀의 `DB_PASSWORD` 입니다. 이 역할은 `watchnyang`, `litellm` DB 에 접속하지 못합니다.

10-base 를 apply 해 빈 비밀을 만든 뒤 비밀번호를 한 번 넣습니다.

```sh
aws secretsmanager put-secret-value --secret-id watchnyang/web-demo --query VersionId \
  --secret-string "$(jq -n --arg p "$(openssl rand -hex 32)" '{DB_PASSWORD: $p}')"
```

웹 앱(`gitops/ops-web`)은 같은 비밀에서 `JWT_SECRET_KEY`, `AUDIT_HMAC_KEY`, `PII_ENCRYPTION_KEYS`, `PII_HMAC_KEY` 도 읽습니다. PII 키를 바꾸면 이미 저장한 개인정보를 읽지 못하므로 다시 만들지 않습니다.

그다음 `terraform/sql/web-demo-db.sql` 을 실행합니다. 테이블은 웹의 `alembic upgrade head` 가 만듭니다.

```sh
dbs="$(terraform -chdir=terraform/envs/dev/10-base output -json databases)"
{
  aws secretsmanager get-secret-value --secret-id "$(jq -r .ops.master_secret_arn <<<"$dbs")" --query SecretString --output text | jq -r .password
  aws secretsmanager get-secret-value --secret-id watchnyang/web-demo --query SecretString --output text | jq -r .DB_PASSWORD
  cat terraform/sql/web-demo-db.sql
} | kubectl run web-demo-db --rm -i --restart=Never --image=postgres:17 \
  --overrides='{"apiVersion":"v1","spec":{"nodeSelector":{"role":"ops"},"tolerations":[{"key":"role","operator":"Equal","value":"ops","effect":"NoSchedule"}]}}' \
  --env PGHOST="$(jq -r .ops.address <<<"$dbs")" --env PGUSER=maemusae --env PGDATABASE=ops --env PGSSLMODE=require \
  -- sh -c 'read -r PGPASSWORD && read -r WEB_DB_PASSWORD && export PGPASSWORD WEB_DB_PASSWORD && exec psql'
```

### service DB 역할 만들기

매무새 LiteLLM 은 service 인스턴스의 `litellm` DB 에 `litellm_app` 으로 접속합니다. `terraform/sql/service-db-roles.sql` 이 만듭니다. 위 명령에서 `.ops` 를 `.service` 로, `ops-db-roles` 를 `service-db-roles` 로, `PGDATABASE=ops` 를 `PGDATABASE=service` 로 바꾸고, `--overrides` 의 노드 역할 `ops` 두 곳을 `app` 으로 바꿔 실행합니다. service DB 는 app 노드에서 오는 접속만 받습니다.

## LiteLLM

매무새와 와치냥은 LiteLLM 을 따로 쓴다. 와치냥이 멈춰도 매무새의 AI 분석은 된다. OpenAI 실제 키는 LiteLLM 만 갖고, 앱은 자기 네임스페이스의 `http://litellm:4000` 을 가상 키로 부른다.

| | 매무새 | 와치냥 |
| --- | --- | --- |
| 정의 | `gitops/maemusae/litellm/` | `gitops/ops/litellm/` |
| Argo 앱 | `maemusae-litellm` | `litellm` |
| 노드 | app | ops |
| DB | RDS service 의 `litellm` | RDS ops 의 `litellm` |

이미지, 모델, 가림 설정, 연결 풀 같은 공통 정의는 `gitops/litellm/` 한 곳에 있고 두 폴더가 이것을 불러 쓴다. 가림 설정을 고치면 양쪽에 같이 적용된다.

| 비밀 | 값 | 쓰는 곳 |
| --- | --- | --- |
| `watchnyang/openai`, `maemusae/openai` | OpenAI 키 문자열 | 각 LiteLLM |
| `watchnyang/litellm`, `maemusae/litellm` | `{"master_key", "salt_key"}` JSON | 각 LiteLLM 과 키 등록 Job |
| `watchnyang/ops-llm-key` | 가상 키 문자열 | OPS api, worker. 키 등록 Job |
| `services/maemusae/llm-key` | 가상 키 문자열 | 매무새 api. 키 등록 Job |
| `watchnyang/web-demo` 의 `LLM_KEY` | 가상 키 문자열 | 와치냥 Web. 키 등록 Job |

- 가상 키는 Secrets Manager 값 그대로 LiteLLM 에 등록한다. Argo 동기화마다 PostSync Job(`keys.py`)이 없으면 만들고 있으면 모델, 예산, 분당 요청 수를 맞춘다. 예산을 넘으면 LiteLLM 이 422 `budget_exceeded` 로 막는다.
- 가상 키와 사용량은 자기 RDS 의 `litellm` DB(소유자 `litellm_app`)에 있다. 한 달 사용 금액도 따로 센다. LiteLLM 이 시작할 때 스스로 마이그레이션한다. 접속은 IAM 토큰(`IAM_TOKEN_DB_AUTH`)이고 만료 전에 LiteLLM 이 새로 받는다.
- `salt_key` 는 DB 에 저장하는 값의 암호화 키라 한 번 넣은 뒤 바꾸지 않는다.
- 본문은 남기지 않는다(`turn_off_message_logging`). 모델로 보내기 전에 이메일, 휴대폰 번호, 주민등록번호, OpenAI, AWS, GitHub 키를 가린다(`pii-mask`).
- NetworkPolicy 로 같은 네임스페이스만 4000 번에 붙을 수 있다.
- 와치냥 LiteLLM 만 가드레일(`watchnyang-guardrail`)을 부를 수 있다. 매무새 LiteLLM 에는 없다. 지금은 `default_on: false` 라 키나 요청에서 켠 것만 거친다. 가드레일이 응답하지 않거나 5초를 넘기면 호출을 막는다(Fail-Closed).

처음 한 번 값을 넣는다. 값은 화면에 찍지 않는다.

```sh
aws secretsmanager put-secret-value --secret-id watchnyang/openai \
  --secret-string "$(aws secretsmanager get-secret-value --secret-id maemusae/openai --query SecretString --output text)"
for id in watchnyang/litellm maemusae/litellm; do
  aws secretsmanager put-secret-value --secret-id "$id" \
    --secret-string "$(jq -n --arg m "sk-$(openssl rand -hex 24)" --arg s "$(openssl rand -hex 32)" '{master_key: $m, salt_key: $s}')"
done
for id in watchnyang/ops-llm-key services/maemusae/llm-key; do
  aws secretsmanager put-secret-value --secret-id "$id" --secret-string "sk-$(openssl rand -hex 24)"
done
```

매무새 api 는 서버 키 호출만 LiteLLM 으로 보낸다(SERVICE #20, `LLM_BASE_URL`). `OPENAI_API_KEY` 에는 가상 키 `services/maemusae/llm-key` 가 들어간다. 사용자가 넣은 본인 키는 SERVICE 가 OpenAI 로 바로 보낸다.

와치냥 Web 의 가상 키는 `gpt-4o-mini` 만 부를 수 있고 한도는 30일 5달러, 분당 20회다. `LLM_KEY` 가 비밀에 없으면 `litellm-keys` ExternalSecret 이 갱신되지 않으므로 먼저 넣는다.

### 가드레일

코드는 SECURITY-watch-nyang `guardrail/` 이고, 이미지는 그 레포 CI 가 ECR `guardrail` 에 올린다.

| 항목 | 값 |
| --- | --- |
| 정의 | `gitops/ops/templates/guardrail.yaml`(Argo 앱 `ops`). `images.yaml` 에 `guardrail` 줄이 있을 때만 뜬다 |
| 노드, 주소 | ops, `http://guardrail.watchnyang.svc.cluster.local:8000` |
| LiteLLM 설정 | `gitops/ops/litellm/guardrail.yaml` 이 공통 `config.yaml` 을 `include` 하고 가드레일만 더한다. 와치냥 LiteLLM 은 이 파일로 뜬다 |
| 부르는 주소 | LiteLLM Generic Guardrail API `POST /beta/litellm_basic_guardrail_api` (보안팀이 만든다) |
| AI 모델 | `GUARDRAIL_ENABLE_ML=false`. 이미지 기본값은 true 이고 메모리 한도 256Mi 를 넘는다. 정규식 규칙만 쓴다 |

비밀, DB, IAM, 지표는 없다. 판단 결과는 stdout JSON 로그로 남는다. NetworkPolicy 로 같은 네임스페이스의 LiteLLM 과 통합 API(ops-api)만 8000 번에 붙고, 밖으로 나가는 연결은 DNS 까지 모두 막는다.

## gitops OPS

`gitops/apps/ops.yaml` 이 `gitops/ops/`(Helm 차트)를 namespace `watchnyang` 에 배포합니다. 이미지는 `gitops/apps/images.yaml` 의 `ops` 하나이고 명령만 다릅니다. 모두 ops 노드에 뜹니다.

| 리소스 | 하는 일 |
| --- | --- |
| `ops-migrate` Job | sync 마다 먼저 돌며 테이블, 테이블 권한, `inf_telemetry` 파티션을 만든다 |
| `ops-partitions` CronJob | 매일 14:10 KST 에 `inf_telemetry` 파티션을 사흘 앞까지 만들고 30일 지난 것을 지운다. migrate 와 같은 소유자 계정이다 |
| `ops-api` Deployment 1개, Service, Ingress `ops-api-alb` | 통합 API. 클러스터 안에서는 monitoring, worker, 승인 봇, kube-bench, 와치냥 웹 api(`web-api`, GET 조회만), 매무새 api 가 부른다. 밖에서는 매무새와 같은 ALB `watchnyang-edge` 의 `ops-api.watchnyang.click` 으로 POST `/api/v1/events`, `/api/v1/ingest/http-summary`, `/api/v1/security/*` 와 와치냥 웹의 GET 조회(`/api/v1/events`, `/logs`, `/metrics/summary`, `/traces*`, `/incidents*`, `/reports*`)만 받고 나머지는 403 이다. 어느 경로든 WAF 가 등록한 IP 밖을 막는다 |
| `ops-worker` Deployment 2개 | 장애 분석, 일일 보고, 스캔 결과 수집, 빠진 이벤트 되살리기 |
| `ops-approvals` Deployment 1개 | Discord 승인 봇 |
| `redis` StatefulSet 1개 | 큐와 캐시. Pod 가 지워지면 비워진다 |

처음 켜는 순서입니다. 앞의 것이 없으면 뒤의 것이 뜨지 않습니다. 노트북에서 따라 할 점검표는 [first-cluster-up.md](first-cluster-up.md)에 있습니다.

1. 10-base 를 apply 해 아래 비밀 세 개를 만들고 값을 넣는다. `watchnyang/alertmanager-token` 값이 비어 있으면 Alertmanager 도 뜨지 않아 모든 경보가 멈춘다. `watchnyang/maemusae-ingest-token` 값이 비어 있으면 통합 API 와 매무새 api 의 비밀 동기화가 멈춘다. 그래서 값을 넣은 뒤에 `gitops/ops` 를 병합한다.
2. 클러스터를 켜고 위 "ops DB 역할 만들기"를 한 번 실행한다. 그 전에는 `ops-migrate` 가 실패하고 나머지 OPS 는 뜨지 않는다. 실행한 뒤 Argo CD 에서 ops 앱을 다시 sync 한다.

와치냥 자신의 경보(`OpsApiDown`, `OpsRedisDown`, `OpsLokiSweepStale`, `OpsEventRejected`, `OpsGuardrailUnavailable`, `OpsDeadLetters`)는 OPS 를 거치지 않고 Alertmanager 가 Discord 로 보냅니다. 규칙은 `gitops/monitoring/alert-rules.yaml` 에 있습니다.

Alertmanager 가 Discord 로 보내는 경보는 모두 `ops-history` 경로로 통합 API 의 `POST /api/v1/alerts/history` 에도 갑니다. 통합 API 는 `inf_alert` 에 이력만 남기고 장애로 접수하지 않습니다. 이 저장이 실패해도 Discord 알림과 장애 접수는 그대로입니다.

매무새 api 는 이벤트(처리하지 못한 예외, 보안 이벤트)와 1분 요청 요약을 `OPS_INGEST_URL`(`http://ops-api.watchnyang.svc.cluster.local:8000`)로 직접 보냅니다. 통합 API 가 저장하면서 지표를 올리고, Prometheus 규칙이 그 지표로 경보를 냅니다. Loki 는 원본 로그 저장과 조회에만 쓰고 경보 규칙(ruler)은 쓰지 않습니다.

| 경보 | 지표(`job="ops-api"`) | 받는 곳 |
| --- | --- | --- |
| `MaemusaeUnhandledException` | `ingest_events_total{event_name="app.exception.unhandled"}` 5분 증가 > 0 | OPS, Discord |
| `MaemusaeHighErrorRate` | `service_http_server_errors_total` / `service_http_requests_total` 5분 > 5%, 2분 지속 | OPS, Discord |
| `MaemusaeSummaryMissing`(수신 끊김 경보) | 지금 시각 - `service_http_summary_received_timestamp_seconds` > 5분. 매무새가 죽어 아무것도 보내지 않는 경우. 한 번도 받지 않았으면 울리지 않는다 | OPS, Discord |
| `SecurityIncidentOpen` | `security_incidents_open{severity=~"P1\|P2"}` > 0. 사건 등급은 `incident_severity` 라벨 | Discord |
| `SecurityLoginFailureSurge` | `ingest_events_total{event_name="auth.login_failed"}` 5분 증가 > 50 | Discord |
| `ExternalUnhandledException` | `ingest_events_total{service="external", event_name="app.exception.unhandled"}` 5분 증가 > 0. 첫 예외도 잡는다 | Discord |
| `ExternalHighErrorRate` | `service="external"` 의 5xx 비율 5분 > 5%, 2분 지속 | Discord |

통합 API 지표의 namespace 는 watchnyang 이라 매무새 경보 세 개는 규칙에서 `namespace: maemusae`, `app: api`, `container: api` 를 붙입니다. 보안 경보는 `kind: security` 를 붙이고, Alertmanager 가 장애로 접수하지 않고 Discord 보안 채널(`discord-security`)로 보냅니다. 클러스터 밖에서 보낸 데이터의 장애 경보는 `kind: external` 을 붙여 장애로 접수하지 않고 Discord 로 보냅니다. 매무새 라벨을 붙이면 OPS 가 매무새 장애로 기록하고 롤백을 제안하기 때문입니다. 통합 API 가 멈춘 동안의 이벤트는 잃습니다. 그동안은 `MaemusaeApiNotReady`, `MaemusaeNoAvailableReplicas` 같은 Pod 상태 경보가 잡습니다.

매무새 api 는 로그, 트레이스, 지표도 OTLP 로 `http://ops-api.watchnyang.svc.cluster.local:8000/otlp` 에 보냅니다([SPEC contracts/service-otlp.md](https://github.com/saebyeok-baesong/SPEC-watch-nyang/blob/main/contracts/service-otlp.md)).

| 무엇 | 어디 |
| --- | --- |
| 주소, 주기, 표본, 로그 끄기 | `gitops/maemusae/templates/config.yaml` 의 `OTEL_*` |
| 토큰 | ExternalSecret `ops-ingest` 가 같은 토큰으로 `OTEL_EXPORTER_OTLP_HEADERS` 를 만든다 |
| 리소스 속성 | `api.yaml` 의 `OTEL_RESOURCE_ATTRIBUTES`. Pod 이름은 Downward API, `service.version` 은 이미지 digest 앞 12자 |
| 저장 | 통합 API 가 `infra_incident.inf_telemetry` 에 쓴다. 받은 날 파티션, 30일 |
| 지표 넘기기 | 통합 API 가 Prometheus OTLP 수신기(`enableOTLPReceiver`)로 보낸다. 리소스 속성 `namespace`, `container`, `pod` 를 라벨로 올리고(`promoteResourceAttributes`), 다시 보낸 지표를 받게 `outOfOrderTimeWindow: 2h` 를 둔다. `job` 은 `maemusae-api` 다 |
| 로그 | 통합 API 가 가드레일(`fast`)로 가려 DB 에 둔다. 접근 로그와 감사 로그는 보내지 않는다. stdout 로그는 Alloy 가 Loki 로 보낸다 |
| 트레이스 | DB 에만 둔다 |

아직 없는 것은 다음과 같습니다.

- 코드 읽기 App 의 키. 없는 동안 OPS 는 수정안 없이 원인 분석까지만 한다.

OPS 프로그램은 서로 다른 토큰으로 통합 API 를 부릅니다. 토큰 하나가 새도 다른 프로그램의 일은 하지 못합니다.

| 비밀 | 값 | 쓰는 곳 |
| --- | --- | --- |
| `watchnyang/ops` | `{"WORKER_TOKEN", "APPROVALS_TOKEN", "SECURITY_REPORT_TOKEN", "ACTOR_HMAC_KEY"}` JSON | 통합 API 가 앞의 셋을, worker 와 승인 봇은 자기 토큰만 받는다. `ACTOR_HMAC_KEY` 는 승인 봇만 받는다 |
| `watchnyang/alertmanager-token` | 토큰 문자열 | Alertmanager 가 보내고 통합 API 가 확인한다 |
| `watchnyang/web-demo` | `{"DB_PASSWORD", "JWT_SECRET_KEY", "AUDIT_HMAC_KEY", "PII_ENCRYPTION_KEYS", "PII_HMAC_KEY", "LLM_KEY"}` JSON | 와치냥 Web 시연 환경 |
| `watchnyang/maemusae-ingest-token` | 토큰 문자열 | 매무새 api 가 `OPS_INGEST_TOKEN` 으로 보내고 통합 API 가 `MAEMUSAE_TOKEN` 으로 확인한다 |

처음 한 번 값을 넣는다. 값은 화면에 찍지 않는다. `ACTOR_HMAC_KEY` 를 바꾸면 같은 승인자의 가명이 달라지므로 다시 넣지 않는다.

```sh
aws secretsmanager put-secret-value --secret-id watchnyang/ops --query VersionId --secret-string "$(
  jq -n --arg w "$(openssl rand -hex 32)" --arg a "$(openssl rand -hex 32)" --arg s "$(openssl rand -hex 32)" --arg h "$(openssl rand -hex 32)" \
    '{WORKER_TOKEN: $w, APPROVALS_TOKEN: $a, SECURITY_REPORT_TOKEN: $s, ACTOR_HMAC_KEY: $h}')"
aws secretsmanager put-secret-value --secret-id watchnyang/alertmanager-token --query VersionId --secret-string "$(openssl rand -hex 32)"
aws secretsmanager put-secret-value --secret-id watchnyang/maemusae-ingest-token --query VersionId --secret-string "$(openssl rand -hex 32)"
```

## 자원 정리 문서와 다른 점

| 문서 | 이 레포 | 이유 |
| --- | --- | --- |
| §1, §2.1 NAT Gateway 상시 | NAT Gateway 는 20-eks(코어타임), EIP 만 상시 | 노드가 없을 때 NAT 를 쓸 곳이 없다. [결정 기록](decisions.md) 참고 |
| §2.1 private 라우팅 테이블에 `0.0.0.0/0 → NAT` | 10-base 의 테이블에는 기본 경로가 없고 20-eks 가 `aws_route` 로 더하고 지운다 | NAT 와 수명을 맞춘다 |
| §3.3 코어타임 09:30-18:00 | 평일 13:40-17:30 KST | [결정 기록](decisions.md) 참고 |
| §4.3 approvals 에 Argo CD 롤백 권한 필요 | Argo CD 권한을 주지 않는다. approvals 는 INFRA 레포에 revert PR 을 열고 merge 해서 되돌린다 | Git 이 배포 기록의 원본으로 남는다. IAM 이나 Argo CD RBAC 설정이 필요 없다 |
| §6 ECR 이미지 FE, BE, webhook, worker, approvals, migrate | `web`, `api`(SERVICE-maemusae 가 push), `ops`(OPS 가 push), `ops-web`, `ops-web-api`(SERVICE-watch-nyang 이 push), `guardrail`(SECURITY-watch-nyang 이 push) 6개 | migrate 는 api 이미지로 `alembic upgrade head` 를 돌려 따로 두지 않는다. OPS 는 이미지 하나에 진입점 api, worker, approvals 를 둔다. [결정 기록](decisions.md) 참고 |
| §6 Secrets Manager 에 OpenAI 키, Discord 웹훅, DB 접속 정보 | `maemusae/openai`, `maemusae/discord`(봇 토큰), `maemusae/github-rollback-app`(롤백 App 의 ID, 설치 ID, private key 를 담은 JSON)와 RDS 마스터 비밀 | 승인 봇에는 웹훅 대신 봇 토큰을 둔다. 웹훅은 경보 채널용 `maemusae/discord-alerts-webhook` 하나만 둔다. 롤백 App 은 approvals 가 INFRA 에 PR 을 열고 merge 할 때 쓴다 |
| 문서에 없음 | private 버킷의 `security-scans/`, 저장소별 스캔 업로드 역할, `ops-worker` 의 읽기 권한 | 위 "보안 스캔 업로드" |
| §6 CloudWatch NLB 지표 | RDS 경보만 만든다 | 위 "ALB 경보는 미리 만들 수 없습니다" |
| §6 CloudWatch 로그 그룹 | Discord 경보 Lambda 의 로그 그룹 하나(14일)만 만든다 | 앱과 플랫폼 로그는 Loki 로 간다. 컨트롤 플레인 로그는 매일 지우는 클러스터라 끈다 |
| §5.1 RDS x3 (security, incident, service) | RDS 2개. 둘 다 코어타임에만 켜고, ops 안에 watchnyang, litellm DB 를 둔다. infra_incident, security 는 watchnyang 안의 스키마다 | [결정 기록](decisions.md)의 RDS 대수 행 참고 |
| §5.2 S3 uploads, loki 와 CloudTrail 버킷 | S3 2개. public 과, 접두사(`mms/`, `loki/`, `cloudtrail/`, `security-scans/`)로 나눈 private | 위 "S3 버킷" |
| 문서에 없음 | DB 전용 서브넷 2a, 2c 와 기본 경로 없는 라우팅 테이블 | 위 "RDS 는 DB 전용 서브넷에 있습니다" |
| 문서에 없음 | RDS 이벤트 구독 | [결정 기록](decisions.md) 참고 |
| 문서에 없음 | Prometheus 데이터용 상시 EBS 볼륨 | 위 "Prometheus 데이터 볼륨" |
| §8 `pod-identity` 모듈이 역할과 연결을 함께 만든다 | 모듈은 역할만, 연결은 20-eks root | 위 "Pod Identity 역할은 10-base 에" |
| §8 `rds` 모듈을 3번 호출 | `module "rds"` 하나를 `for_each = var.databases` 로 2번 | DB 를 더하고 빼는 일이 변수 한 줄이다 |
| §8 10-base 에 network 모듈 | network 모듈이 노드 보안 그룹, 노드그룹 역할 그룹, RDS 마다의 보안 그룹도 만든다 | §2.3 이 네트워크 절에 있고, 두 그룹 모두 상시여야 한다 |

## Argo CD 와 애드온 설치

30-platform 은 LB Controller, External Secrets, Argo CD 를, 영역 ID 가 있으면 ExternalDNS 도 Helm 으로 설치합니다. LB Controller 웹훅이 Service 생성을 가로채서, 나머지 차트는 LB Controller 가 뜬 뒤 설치합니다. Argo CD 다음에 `argocd-apps` 차트로 root 앱을 만들고, root 앱이 `gitops/apps/` 의 Application 을 읽습니다 (저장소는 변수 `gitops_repo_url`, `main` 브랜치). kube-prometheus-stack, Loki, Alloy, Traefik, kube-bench, 앱은 Argo CD 가 `gitops/` 에서 설치합니다.

## Alloy 가 보내는 곳

매무새 쪽 수집은 Alloy 만 한다([SPEC adr/0002](https://github.com/saebyeok-baesong/SPEC-watch-nyang/blob/main/adr/0002-observability-separation.md)). 라벨과 로그 형식은 [SPEC contracts/log-shipping.md](https://github.com/saebyeok-baesong/SPEC-watch-nyang/blob/main/contracts/log-shipping.md) 를 따른다. 받는 쪽 Loki(`gitops/apps/loki.yaml`)와 kube-prometheus-stack(`gitops/apps/kube-prometheus-stack.yaml`)은 아래 주소와 설정을 맞춰 두었다.

| 보내는 것 | 주소 | 받는 쪽이 맞출 것 |
| --- | --- | --- |
| Pod 로그, Pod 이벤트(`job="kube-events"`) | `http://loki-gateway.monitoring.svc.cluster.local/loki/api/v1/push` | Loki Helm 릴리스 이름 `loki`, gateway 켬, `auth_enabled: false`. OPS 는 테넌트 헤더를 보내지 않는다 |
| 지표(api `/metrics`, kube-state-metrics, `api-ready` 탐침) | `http://kube-prometheus-stack-prometheus.monitoring.svc.cluster.local:9090/api/v1/write` | 릴리스 이름 `kube-prometheus-stack`, `prometheus.prometheusSpec.enableRemoteWriteReceiver: true`, kube-state-metrics ServiceMonitor 끔(Alloy 가 `job="kube-state-metrics"` 로 이미 보낸다) |

모든 로그와 지표에 `cluster="maemusae"` 가 붙는다. 로그는 `maemusae` namespace(매무새 api, web)와 `watchnyang` namespace(OPS 인프라 이벤트 로그, `event_name` 은 `inf.` 접두)를 모은다. Pod 이벤트와 지표는 지금처럼 `maemusae` 만 모은다. 와치냥을 다른 클러스터로 옮기면 두 주소만 내부 NLB 로 바꾼다.

## gitops 매무새 앱

`gitops/apps/maemusae.yaml` 이 `gitops/maemusae/`(Helm 차트)를 namespace `maemusae` 에 배포합니다. 이미지는 차트 values 대신 `gitops/apps/images.yaml`([SPEC contracts/images-yaml.md](https://github.com/saebyeok-baesong/SPEC-watch-nyang/blob/main/contracts/images-yaml.md))을 valueFiles 로 읽어서, CI 의 이미지 PR 과 OPS 롤백 PR 은 그 파일 한 줄만 바꿉니다. root 앱은 `images.yaml` 을 매니페스트로 적용하지 않게 뺍니다. sync wave 순서는 설정과 비밀(-1), migrate Job(0), api 와 web(1) 입니다. migrate 가 실패하면 api, web 은 바뀌지 않습니다.

| 자원 | 내용 |
| --- | --- |
| `api` Deployment, Service, ServiceAccount | 8000. 서비스 계정 `api` 에 Pod Identity(`pod_identities.api`)가 붙어 S3 를 키 없이 쓴다 |
| `web` Deployment, Service | 3000. `/api` 프록시 주소는 이미지 빌드 때 `http://api.maemusae.svc:8000` 으로 고정된다 |
| NetworkPolicy 2개(`api`, `web`) | `api` 는 ALB 가 놓인 퍼블릭 서브넷(`values.yaml` 의 `albSubnetCidrs`), `web`, monitoring 네임스페이스(Alloy)에서만, `web` 은 같은 퍼블릭 서브넷에서만 받는다. 새로 부르는 곳이 생기면 `network-policy.yaml` 에 더한다 |
| `migrate` Job | api 이미지로 `alembic upgrade head` 만. 관리자 시드는 SERVICE `seed-admin` 이 따로 한다 |
| Ingress `maemusae-alb` (alb) | 인터넷용 ALB `watchnyang-edge`(2a, 2c, IngressGroup `watchnyang-edge`), HTTPS(ACM), http→https, WAF. ALB 공통 설정(이름, scheme, 서브넷, TLS 정책, WAF)은 ops-api, web-alb Ingress 에도 같은 값으로 두어 세 Argo 앱 중 어느 쪽이 먼저 동기화돼도 같은 ALB 가 만들어진다. ops-api Ingress 는 같은 ALB 에 먼저 보는 규칙을 더한다. `watchnyang.click` 은 와치냥 Web(`gitops/ops-web` Ingress `web-alb`)으로 가고, 나머지는 `/api` → api, `/` → web. Route53 레코드는 `alb.hostnames` 로 ExternalDNS 가 만든다 |
| SecretStore, ExternalSecret 3개 | `maemusae/api`(JSON), `services/maemusae/llm-key`(가상 키 문자열), service RDS 마스터 비밀 → `DATABASE_URL` |

앱 Pod 는 모두 `role=app` 노드에 뜹니다(nodeSelector, toleration). 도메인과 SES 가 없어 `APP_ENV=dev` 로 띄웁니다. production 은 https 쿠키, 운영 도메인, SMTP 가 없으면 시작하지 않습니다.

10-base apply 뒤 채울 값:

| 자리 | 파일 | 값 |
| --- | --- | --- |
| `<ACCOUNT_ID>` | `templates/config.yaml` | 계정 ID |
| `<service RDS 주소>` | `templates/secrets.yaml` | `terraform output -json databases` 의 `service.address` |
| `<service RDS 마스터 비밀 ARN>` | `templates/secrets.yaml` | 같은 output 의 `service.master_secret_arn` |
| `000000000000...@sha256:000...` 자리표시 | `gitops/apps/images.yaml` | SERVICE 이미지 CI 의 첫 PR 이 실제 이미지 주소로 바꾼다 |

비밀 값은 사람이 한 번 넣습니다.

```bash
aws secretsmanager put-secret-value --secret-id maemusae/api --secret-string \
  '{"JWT_SECRET_KEY":"<openssl rand -hex 32>","PII_ENCRYPTION_KEYS":"1:<키>","PII_HMAC_KEY":"<키>"}'
aws secretsmanager put-secret-value --secret-id maemusae/openai --secret-string '<OpenAI 키>'
```

PII 키는 SERVICE `backend` 에서 `uv run python -m app.crypto.keygen` 으로 만듭니다. 잃으면 암호화한 개인정보를 되살릴 수 없으니 Secrets Manager 밖에도 따로 보관합니다.

## 운영 결정

운영 결정 표와 결정 이력은 [인프라 결정 기록](decisions.md)으로 옮겼습니다.
