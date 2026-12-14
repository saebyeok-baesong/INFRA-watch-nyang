---
name: verify-watchnyang
description: WatchNyang AWS 환경(EKS, Argo CD, https://maemusae.watchnyang.click)이 실제로 동작하는지 확인하고 증거를 남긴다. 배포나 인프라 변경 뒤, 접속이 안 될 때, Argo CD, Grafana, 지표 화면을 열어야 할 때 쓴다.
---

# WatchNyang 확인

사용자가 쓰는 화면은 `https://maemusae.watchnyang.click` 이다. 배포는 Argo CD 가 `gitops/` 를 읽어서 한다. 지금까지 된 일과 남은 일은 [STATUS.md](STATUS.md), 기능별 확인 방법은 [features/README.md](features/README.md) 에 있다.

모든 명령은 INFRA 레포 루트에서 실행한다. AWS 프로필은 기본이 `watchnyang` 이고 `AWS_PROFILE` 로 바꾼다. `aws`, `kubectl`, `curl` 이 필요하다. 스크립트는 임시 kubeconfig 를 써서 `~/.kube/config` 를 건드리지 않는다.

## Launch

클러스터를 올리면 EKS, 노드 2대, NAT, NLB 요금이 나온다. **사용자가 요청할 때만** 올린다.

```sh
export AWS_PROFILE=watchnyang AWS_REGION=ap-northeast-2
export TF_VAR_aws_account_id="$(aws sts get-caller-identity --query Account --output text)"
export TF_VAR_admin_principal_arns='["<bootstrap output apply_role_arn>"]'
terraform/eks.sh up
```

- 13~17분 걸린다(774초, 1007초 측정). 그 뒤 Argo CD 가 앱을 배포하는 데 몇 분 더 걸린다.
- 준비 완료는 `verify.sh doctor` 와 `verify.sh site` 가 모두 `ok` 인 상태다.
- 내리기는 `terraform/eks.sh down`, 이어서 `terraform/eks.sh leftovers` 다. 데이터가 있는 RDS 와 S3 는 남는다.

## Doctor

읽기만 한다. 이상하면 먼저 실행한다.

```sh
.claude/skills/verify-watchnyang/scripts/verify.sh doctor
```

클러스터 상태, 노드 수, Argo CD 앱, api 와 web, ExternalDNS 소유 TXT 를 본다. `argocd maemusae` 는 OpenAI 키가 비어 있으면 Degraded 라서 `info` 로만 보인다.

## Drive

| 명령 | 하는 일 |
| --- | --- |
| `verify.sh site` | 공개 주소로 화면, API, http 리다이렉트를 확인하고 api 지표가 밖에 없는지 본다 |
| `verify.sh observe` | Argo CD, Traefik 지표, api 지표에 임시 포트로 접속해 200 을 확인하고 닫는다 |
| `verify.sh tunnel argocd` | 브라우저용 통로를 연다. `Ctrl+C` 로 닫는다 |
| `verify.sh tunnel traefik-metrics` | `http://localhost:9100/metrics` |
| `verify.sh tunnel api-metrics` | `http://localhost:18001/metrics` |

로그인과 파일 업로드는 사람이 브라우저에서 한다. 관리자 비밀번호를 스크립트나 대화에 넣지 않는다.

## Evidence

```sh
.claude/skills/verify-watchnyang/scripts/verify.sh evidence
```

`~/watchnyang-evidence/<날짜-시각>/` 에 검사 결과, 노드, Argo CD 앱, Pod, 응답 헤더와 화면 HTML 을 남긴다. 위치는 `EVIDENCE_DIR` 로 바꾼다. 실패가 하나라도 있으면 종료 코드가 1 이다.

- 공개 주소로 확인한다. Pod 안에서 부른 결과는 사용자 경로의 증거가 아니다.
- 200 만 보지 않는다. Next.js 는 없는 주소에도 200 을 준다. 본문을 확인한다.
- 업로드는 화면 성공과 함께 S3 에 객체가 생겼는지 본다.

## Cleanup

스크립트는 자기가 연 port-forward 와 임시 kubeconfig 만 지운다. 증거 폴더는 남는다. 클러스터는 내리지 않는다.

## 동시에 쓰지 않기

환경이 하나(`dev`)라 두 사람이 동시에 배포나 `eks.sh` 를 돌리지 않는다. `doctor`, `site`, `observe` 는 읽기라 같이 돌려도 된다. `observe` 는 로컬 포트 28443, 29100, 28000 을 쓴다.
