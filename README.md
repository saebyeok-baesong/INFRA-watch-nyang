# INFRA-watch-nyang

WatchNyang EKS 환경의 인프라와 배포 정의입니다. Argo CD는 이 레포의 `gitops/`만 바라봅니다. Terraform 구성은 인프라 리드가 정리한 EKS Terraform 자원 정리 문서를 기준으로 합니다.

| 경로 | 내용 | 담당 |
| --- | --- | --- |
| `terraform/bootstrap/` | state 버킷, GitHub OIDC 공급자, INFRA plan/apply 역할. 계정마다 한 번 적용 | infra |
| `terraform/modules/` | `network`, `rds`, `eks`, `pod-identity`, `platform`. 아래 층들이 부르는 모듈 | infra |
| `terraform/envs/dev/10-base/` | 늘 켜 두는 층. VPC, DB 전용 서브넷, NAT 용 EIP, RDS 2개(service, ops)와 경보, RDS 이벤트 구독, Prometheus 데이터용 EBS 볼륨, S3 2개(public, private), ECR, Secrets Manager, SES, CloudTrail, 예산, Pod Identity 역할, ECR push 역할, 보안 스캔 업로드 역할 | infra |
| `terraform/envs/dev/20-eks/` | 코어타임 층. NAT Gateway, EKS, 노드그룹 3개(app, ops, platform), 애드온, Pod Identity 연결 | infra |
| `terraform/envs/dev/30-platform/` | 코어타임 층. LB Controller, External Secrets, ExternalDNS(도메인이 있을 때), Argo CD | infra |
| `terraform/eks.sh` | 코어타임 층 올리기, 내리기, 남은 리소스 확인 | infra |
| `gitops/` | Argo CD app-of-apps, 앱과 관측 스택(kube-prometheus-stack, Loki, Alloy) | infra |
| `gitops/security/` | 보안 정책, kube-bench, NetworkPolicy (아직 없음) | security |
| `iam/policies/` | Terraform 이 읽는 IAM 정책 문서 | security, infra |

층마다 state 가 따로라서 `20-eks` 와 `30-platform` 만 매일 만들고 지웁니다. 두 층은 `terraform_remote_state` 로 `10-base` 를, `30-platform` 은 `20-eks` 도 읽습니다. 자원 정리 문서의 항목이 어느 파일에 있는지, 문서와 다른 점은 [docs/architecture.md](docs/architecture.md)에 있습니다. 개발 현황, 앞으로 할 일, 결정 기록을 포함한 문서 목록은 [docs/README.md](docs/README.md)에 있습니다. 레포 구조를 정한 배경은 [SPEC adr/0001](https://github.com/saebyeok-baesong/SPEC-watch-nyang/blob/main/adr/0001-repo-structure.md)을 보세요.

## 처음 적용하기

적용 순서는 bootstrap, 10-base, 20-eks, 30-platform 입니다. 공개 저장소라 계정 ID 와 메일 주소는 파일에 두지 않고 환경 변수로 넘깁니다. 아래 명령은 Terraform 1.11.1 이상과 관리자 권한의 AWS 자격 증명이 있다고 가정합니다.

```sh
export TF_VAR_aws_account_id=<12자리 계정 ID>
export TF_VAR_alert_email=<예산 알림, RDS 경보와 이벤트를 받을 메일>
```

1. 새 계정이면 bootstrap 을 로컬 state 로 적용합니다(아래 bootstrap state 문단 참고). 계정에 GitHub OIDC 공급자가 이미 있으면 `-var create_github_oidc_provider=false` 를 붙입니다.

	```sh
	terraform -chdir=terraform/bootstrap init
	terraform -chdir=terraform/bootstrap apply
	```

2. bootstrap output 과 아래 값을 GitHub 저장소 설정에 넣습니다.
	- 변수 `AWS_ACCOUNT_ID`, `AWS_PLAN_ROLE_ARN`, `AWS_APPLY_ROLE_ARN`
	- 비밀 `ALERT_EMAIL`
	- Environment `production` 에 승인 규칙, Environment `eks` 에 배포 브랜치 `main` 제한
	- 변수 `EKS_ADMIN_PRINCIPAL_ARNS` 에 클러스터 관리자 ARN 목록을 JSON 으로. 예: `["arn:aws:iam::<계정>:role/maemusae-gha-apply"]`

3. 10-base 를 적용합니다. 이후에는 `main` 에 merge 하면 `.github/workflows/terraform.yml` 이 `production` 승인 뒤 적용합니다. 적용 뒤 SNS 확인 메일의 링크를 눌러야 RDS 경보와 이벤트가 옵니다.

	```sh
	terraform -chdir=terraform/envs/dev/10-base init -backend-config=backend.hcl -backend-config="bucket=maemusae-tfstate-$TF_VAR_aws_account_id"
	terraform -chdir=terraform/envs/dev/10-base apply
	```

4. Secrets Manager 비밀에 값을 넣습니다. 10-base 는 빈 비밀(`maemusae/openai`, `maemusae/smtp`, `maemusae/discord`, `maemusae/github-rollback-app`, `maemusae/discord-alerts-webhook`, `maemusae/discord-security-webhook`, `maemusae/grafana`, `maemusae/argocd`)만 만들고, 값은 state 에 남지 않게 CLI 로 넣습니다. `maemusae/discord` 에는 봇 토큰만 넣습니다. 승인 역할 ID 는 비밀이 아니라 OPS 설정입니다. `maemusae/github-rollback-app` 에는 롤백 App 의 private key 를 넣습니다(아래 GitHub 설정). `maemusae/discord-alerts-webhook` 에는 경보 채널의 웹훅 URL 만 문자열로 넣습니다. alerts 주제를 구독한 Lambda 가 읽어 RDS 경보와 이벤트를 Discord 로 보냅니다. `maemusae/discord-security-webhook` 에는 보안 경보 채널의 웹훅 URL 만 문자열로 넣습니다. Alertmanager 가 `kind="security"` 경보를 이 채널로 보냅니다. `maemusae/grafana` 에는 Grafana 관리자(admin) 비밀번호만 문자열로 넣습니다. 값이 없으면 Grafana 가 뜨지 않습니다. `maemusae/argocd` 에는 Argo CD 관리자(admin) 비밀번호만 문자열로 넣습니다(아래 "접속").

	```sh
	aws secretsmanager put-secret-value --secret-id maemusae/openai --secret-string '<OpenAI 키 문자열. JSON 아님>'
	aws secretsmanager put-secret-value --secret-id maemusae/discord-alerts-webhook --secret-string 'https://discord.com/api/webhooks/<id>/<token>'
	aws secretsmanager put-secret-value --secret-id maemusae/discord-security-webhook --secret-string 'https://discord.com/api/webhooks/<id>/<token>'
	aws secretsmanager put-secret-value --secret-id maemusae/grafana --secret-string "$(openssl rand -base64 24)"
	```

	`maemusae/smtp` 에는 SES SMTP 아이디와 비밀번호를 JSON 으로 넣습니다. 10-base 가 만든 IAM 사용자 `maemusae-ses-smtp` 의 액세스 키로 만들고, 키는 화면에 띄우지 않습니다. SES 가 샌드박스인 동안은 SES 에서 인증한 주소로만 메일이 갑니다.

	```sh
	terraform/ses-smtp-key.sh
	```

5. 20-eks 와 30-platform 을 올립니다. 평일 13:40 KST 에 `.github/workflows/eks.yml` 이 자동으로 올리게 하려면 저장소 변수 `EKS_SCHEDULE_ENABLED=true` 를 넣습니다.

	```sh
	terraform/eks.sh up
	```

	`eks.sh up` 은 주말(KST)에는 올리지 않습니다. 정리는 GitHub 예약 실행이 자주 빠지므로 EventBridge 규칙 `maemusae-eks-sweep` 이 매일 17:30, 22:30 KST 에 `eks.yml` 의 sweep 을 부릅니다. 10-base 적용 뒤 이 저장소에 Actions 읽기·쓰기 권한만 준 fine-grained 토큰을 만들어 연결에 넣습니다. 토큰 만료 전에 같은 명령으로 바꿉니다.

	```sh
	read -rs TOKEN && aws events update-connection --name maemusae-github-actions --authorization-type API_KEY \
	  --auth-parameters "{\"ApiKeyAuthParameters\":{\"ApiKeyName\":\"Authorization\",\"ApiKeyValue\":\"Bearer $TOKEN\"}}" && unset TOKEN
	```

6. 10-base output 을 다른 레포 설정에 옮깁니다. `ecr_push_role_arns` 와 `security_scan_role_arns` 는 각 저장소 CI 가 assume 할 역할, `security_scan_bucket` 과 `security_scan_prefix` 는 스캔 결과를 올릴 버킷과 접두사입니다. `prometheus_volume.id` 는 gitops 의 Prometheus 정적 PV 에 넣습니다([docs/architecture.md](docs/architecture.md#prometheus-데이터-볼륨)).

bootstrap state 도 S3(`bootstrap/terraform.tfstate`)에 있습니다. 새 계정에서 처음 적용할 때는 state 버킷이 없으므로 `terraform/bootstrap/versions.tf` 의 `backend "s3" {}` 를 잠시 빼고 1번을 실행한 뒤, 되돌려 놓고 state 를 옮깁니다. 이미 적용한 계정에서는 `-migrate-state` 없이 `init` 합니다.

```sh
terraform -chdir=terraform/bootstrap init -migrate-state -backend-config=backend.hcl -backend-config="bucket=maemusae-tfstate-$TF_VAR_aws_account_id"
```

## GitHub 설정 체크리스트

Terraform 이 만들지 않는 GitHub 쪽 설정입니다. `main` ruleset(PR 필수)과 롤백 App(`watchnyang-rollback`)은 있고, image-PR App 은 아직 만들지 않았습니다. 바꾸거나 만들 때 아래대로 맞춥니다.

GitHub App 은 두 개로 나눕니다. 하나는 CI 가 이미지 태그 PR 을 여는 image-PR App, 다른 하나는 클러스터 안 approvals 봇이 롤백 PR 을 열고 merge 하는 롤백 App 입니다. Discord 승인이 PR 리뷰를 대신하므로 롤백 App 만 `main` ruleset 을 우회합니다. 사람 확인 없이 merge 할 수 있는 App 이라 범위를 최소로 묶습니다.

- [x] 롤백 App 설치 범위는 "Only select repositories" 로 `INFRA-watch-nyang` 하나만 고릅니다.
- [x] 롤백 App 권한은 Contents 읽기·쓰기, Pull requests 읽기·쓰기, Metadata 읽기만 줍니다. Workflows, Administration, Actions, Secrets 권한은 주지 않습니다. webhook 은 끕니다.
- [x] `main` ruleset 의 우회 목록에는 롤백 App 하나만 넣고, 대상 브랜치는 `main` 만입니다. 우회 방식은 PR merge 에만 쓰는 `pull_request` 라서 `main` 직접 push 는 막힙니다. 사람 계정이나 다른 App 은 넣지 않습니다. 우회 범위를 넓히려면 보안팀 리뷰를 거칩니다.
- [x] 롤백 App 의 값은 Secrets Manager `maemusae/github-rollback-app` 에 JSON(`GITHUB_APP_ID`, `GITHUB_APP_INSTALLATION_ID`, `GITHUB_APP_PRIVATE_KEY`)으로 넣습니다. External Secrets 는 이 값을 `watchnyang` namespace 의 approvals 서비스 계정이 쓰는 Secret 으로만 만듭니다. External Secrets 는 서비스별 비밀 읽기 역할로만 비밀을 읽습니다(`docs/architecture.md` "서비스별 비밀 읽기 역할").
- [ ] image-PR App 도 `INFRA-watch-nyang` 하나에만 설치하고 권한은 Contents 읽기·쓰기, Pull requests 읽기·쓰기, Metadata 읽기만 줍니다. ruleset 우회 목록에는 넣지 않습니다.
- [ ] image-PR App key 는 GitHub 조직 secret 에만 두고 AWS 에는 두지 않습니다.
- [ ] image-PR App 은 `image/<앱 묶음>/<커밋>` 브랜치로 PR 을 열고 auto-merge 를 켭니다. 바꿀 수 있는 것은 자기 앱의 `gitops/apps/images.yaml` 줄과 자기 설정 파일(매무새는 `gitops/maemusae/app-config.yaml`)뿐입니다. `image-pr` 워크플로의 `image-pr-guard` 가 `.github/scripts/image_pr_guard.py` 로 검사합니다.
- [ ] 저장소 변수 `IMAGE_PR_APP_BOT` 에 App 의 봇 로그인(`<app 이름>[bot]`)을 넣습니다. 비어 있으면 검사기는 모든 PR 을 통과시킵니다.
- [ ] 저장소 설정에서 auto-merge 를 허용하고, `main` ruleset 에 필수 상태 검사 `image-pr-guard` 를 더합니다. 이 검사가 없으면 auto-merge 가 검사 없이 바로 merge 합니다.
- [ ] App 권한으로는 파일 단위로 막을 수 없습니다. OPS 의 approvals 봇이 merge 전에 변경이 `gitops/apps/images.yaml` 한 파일의 한 줄인지 확인하고, 아니면 merge 하지 않습니다(OPS 에서 구현 중).
- [ ] `gitops/apps/images.yaml` 과 `.github/` 는 CODEOWNERS 에서 infra, 보안팀 담당입니다. 사람이 연 PR 은 둘 중 한 팀의 리뷰를 받습니다.
- [ ] Discord 승인 역할은 처음에 풀스택, 인프라, 보안팀 역할로 두고 나중에 좁힙니다. 역할 ID 는 OPS 설정에 둡니다.

## 코어타임에 올리고 내리기

`eks.sh` 는 수동 실행과 GitHub Actions 스케줄이 같이 씁니다.

| 명령 | 하는 일 |
| --- | --- |
| `eks.sh up` | RDS 2대(service, ops) 시작과 available 대기, 20-eks apply, 노드 Ready 대기, 30-platform apply, Alertmanager 중단 경보 켜기 |
| `eks.sh down` | Alertmanager 중단 경보 끄기, Argo CD 앱 삭제, LoadBalancer Service 와 PVC 정리, ExternalDNS 레코드가 지워질 때까지 대기, 30-platform destroy, 20-eks destroy, RDS 2대 정지, 남은 리소스 확인 |
| `eks.sh sweep` | 코어타임 밖이면 `down`. 층이 이미 없으면 켜진 RDS 만 정지합니다. 매시 5분, 35분에 스케줄이 부릅니다 |
| `eks.sh leftovers` | `Layer=eks` 태그(NAT Gateway 포함), LB Controller 태그, VPC CNI ENI 가 남았는지 확인 |
| `eks.sh connect <대상>` | 아래 "접속" |

코어타임은 평일 13:40 부터 17:30 까지(KST)입니다. `UP_AT`, `CORE_END` 환경 변수로 바꿉니다. 저장소 변수 `EKS_HOLD_UNTIL` 에 `2026-11-24T21:00` 처럼 오늘 날짜와 시각을 넣으면 그날만 `HOLD_MAX`(기본 22:00)까지 늘어납니다. 여러 날 계속 띄워 두려면 저장소 변수 `EKS_ALWAYS_ON` 에 끝낼 KST 시각을 `2026-12-30T00:00` 처럼 넣습니다. 그 시각 전까지 스케줄과 EventBridge 의 `sweep` 이 건너뛰고, 시각이 지나면 다음 `sweep` 이 코어타임 밖이면 내립니다. 끝을 정하지 않으려면 `true` 를 넣지만, 비용이 계속 나가므로 시각을 권합니다. 값을 읽지 못하면 평소처럼 정리합니다. 손으로 `down` 을 고르면 그대로 내려갑니다. 계속 띄우면 시간당 약 0.5 달러(EKS, 노드 3대, NAT, RDS 2대, NLB, 공인 IPv4)가 나갑니다.

RDS 2대(service, ops)는 코어타임에만 켭니다. 클러스터가 없는 시간에는 DB 를 쓰는 앱도 없기 때문입니다. 코어타임 밖에 돌던 탈퇴 계정 정리(SERVICE `account-purge`, 03:00)는 클러스터 안 CronJob(`gitops/maemusae/templates/account-purge.yaml`, 평일 15:00)으로 옮겼습니다. `up`, `down` 은 DB 마다 지금 상태를 먼저 읽고 다를 때만 시작하거나 정지해서, 이미 켜져 있거나 꺼져 있으면 넘어갑니다. RDS 는 정지 7일 뒤 스스로 켜지는데, 그 이벤트(RDS-EVENT-0154)는 Discord 로 알리고 다음 `sweep` 이 다시 끕니다.

`down` 은 층을 지우기 전에 클러스터 안부터 정리합니다. ALB 는 LB Controller 가, Route53 레코드는 ExternalDNS 가 만들어서, 두 컨트롤러가 살아 있을 때 Ingress 와 Service 를 지워야 ALB 와 레코드도 지워집니다. 클러스터가 이미 없으면 30-platform state 의 Helm 릴리스만 비우고 20-eks 를 destroy 합니다.

## 접속

밖으로 열린 주소는 없습니다. 클러스터가 떠 있는 코어타임에만 내 PC 로 포트포워딩해서 들어갑니다. RDS 도 코어타임에만 켜지고, DB 서브넷이라 EKS 노드를 거쳐야 합니다. RDS 보안 그룹이 그 DB 를 쓰는 노드그룹에서만 받아서 `db-service` 는 app 노드, `db-ops` 는 ops 노드를 거칩니다. `AWS_PROFILE` 은 이 계정 자격 증명이어야 하고, DB 는 `session-manager-plugin` 이 필요합니다.

`eks.sh connect` 가 비밀번호를 클립보드에 넣고 포트포워딩을 엽니다. 창을 열어 둔 채 쓰고 Ctrl-C 로 닫습니다.

| 명령 | 주소 | 사용자 | 비밀번호 |
| --- | --- | --- | --- |
| `eks.sh connect argocd` | https://localhost:18443 | admin | `maemusae/argocd`. 고정 |
| `eks.sh connect grafana` | http://localhost:13000 | admin | `maemusae/grafana`. 고정 |
| `eks.sh connect db-service` | localhost:15432, DB `service` | maemusae | RDS 마스터 비밀. 7일마다 RDS 가 바꾼다 |
| `eks.sh connect db-ops` | localhost:15433, DB `watchnyang`(`infra_incident`, `security`, `langgraph`), `litellm` | maemusae | 같음 |

DBeaver 는 PostgreSQL, SSL `require` 로 두고 비밀번호는 저장하지 않습니다. 매일 바뀌는 것은 노드 ID 와 클러스터 주소인데 `connect` 가 그때마다 찾습니다.

Argo CD 비밀번호는 Secrets Manager `maemusae/argocd` 에 처음 한 번 넣습니다. External Secrets 가 bcrypt 해시로 바꿔 `argocd-secret` 에 넣습니다(`gitops/argocd/`). 해시는 만들 때마다 달라서 클러스터를 만들 때 한 번만 동기화합니다. 값을 바꾼 날은 동기화를 다시 부릅니다.

```sh
aws secretsmanager put-secret-value --secret-id maemusae/argocd --secret-string "$(openssl rand -base64 32 | tr -d '/+=' | cut -c1-32)"
kubectl -n argocd annotate externalsecret argocd-admin force-sync="$(date +%s)" --overwrite
```

### 팀원 접속

클러스터 관리자가 아닌 팀원에게는 필요한 일만 엽니다. `terraform/envs/dev/20-eks` 변수 `rbac_groups` 에 IAM 주체와 쿠버네티스 그룹을 넣고, 그 그룹이 할 수 있는 일은 gitops 의 Role 로 정합니다. 지금 있는 그룹은 `watchnyang-port-forward`(통합 API 포트포워딩만, `gitops/ops/templates/port-forward.yaml`) 하나입니다. Secret, 로그, 배포 수정은 주지 않습니다. 클러스터는 매일 새로 만들어서 손으로 넣은 권한은 다음 날 사라집니다.

```sh
aws eks update-kubeconfig --name maemusae --region ap-northeast-2 --profile <내 프로필>
kubectl -n watchnyang port-forward svc/ops-api 18000:8000
```

`/livez`, `/readyz` 말고는 호출하는 프로그램마다 정한 토큰이 있어야 합니다(OPS `app/auth.py`). 풀스택은 읽기(장애 목록, 장애 한 건, 일일 보고)만 되는 `FULLSTACK_TOKEN`(Secrets Manager `watchnyang/ops`)을 `Authorization: Bearer` 로 보냅니다. 컨트롤 플레인은 허용한 IP 에서만 받습니다. 다른 곳에서는 시간 초과가 납니다. 401(`provide credentials`)은 IP 는 통과했지만 위 변수에 내 IAM 주체가 없다는 뜻입니다.

## 로컬 검사

AWS 에 접속하지 않고 root 모듈을 검사합니다. `terraform test` 는 mock provider 로 plan 합니다(`modules/network` 는 mock apply).

```sh
terraform fmt -check -recursive terraform
for d in bootstrap modules/network envs/dev/10-base envs/dev/20-eks envs/dev/30-platform; do
	terraform -chdir=terraform/$d init -backend=false
	terraform -chdir=terraform/$d validate
done
for d in modules/network envs/dev/10-base envs/dev/20-eks envs/dev/30-platform; do
	terraform -chdir=terraform/$d test
done
```

CI 는 같은 검사에 tflint(`terraform/.tflint.hcl`)를 더하고, PR 에서는 10-base 를 plan 합니다.
