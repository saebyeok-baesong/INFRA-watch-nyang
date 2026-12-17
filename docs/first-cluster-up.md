# 새 OPS 를 넣고 클러스터를 처음 올릴 때

2026-12-14 기준입니다. 위에서 아래로 한 번 따라 하면 됩니다. 명령은 macOS 나 Linux 의 bash, zsh 기준이고 `INFRA-watch-nyang` 폴더에서 실행합니다. Windows 는 WSL 에서 실행합니다.

**시간:** 평일 13:40 에서 17:30 사이에만 올립니다. 13:40 전에 올리면 매시 5분, 35분에 도는 정리 작업이 클러스터를 지웁니다. 17:30 뒤까지 쓰려면 [시간을 늘리는 명령](#더-오래-켜-두려면)을 먼저 실행합니다.

## 1. 노트북 준비

필요한 도구는 `git`, `gh`, `aws`, `kubectl`, `jq`, `terraform`(1.11.1 이상)입니다. `eks.sh connect db-service`, `db-ops` 를 쓸 때만 `session-manager-plugin` 이 더 필요합니다.

```sh
gh auth login
aws configure
git clone https://github.com/saebyeok-baesong/INFRA-watch-nyang.git && cd INFRA-watch-nyang
```

`gh` 는 INFRA 저장소에 쓸 수 있는 계정으로, `aws` 는 이 프로젝트 계정의 관리자 사용자로 로그인합니다.

터미널을 새로 열 때마다 아래를 먼저 실행합니다. 첫 줄은 zsh 가 명령 뒤의 `#` 설명을 무시하게 합니다.

```sh
setopt interactive_comments 2>/dev/null || true
export AWS_REGION=ap-northeast-2
export TF_VAR_aws_account_id="$(aws sts get-caller-identity --query Account --output text)"
export TF_VAR_admin_principal_arns="$(gh variable get EKS_ADMIN_PRINCIPAL_ARNS)"
```

`TF_VAR_admin_principal_arns` 를 빼면 GitHub Actions 가 클러스터 관리자가 되지 못해 17:30 자동 정리가 실패합니다.

- [ ] 사전 점검. 오른쪽 값이 나와야 합니다.

```sh
test "$TF_VAR_aws_account_id" = "$(gh variable get AWS_ACCOUNT_ID)" && echo "계정 맞음"      # 계정 맞음
gh pr view 64 --json state -q .state                                                          # MERGED
for s in watchnyang/ops watchnyang/alertmanager-token watchnyang/maemusae-ingest-token maemusae/github-rollback-app maemusae/litellm; do
  aws secretsmanager describe-secret --secret-id "$s" --query 'VersionIdsToStages!=null'      # true 다섯 번
done
aws cloudwatch describe-alarms --alarm-names maemusae-alertmanager-heartbeat \
  --query 'MetricAlarms[0].ActionsEnabled'                                                    # false
```

PR 64 는 승인 봇에 롤백 키를 주고 OPS 를 새 이미지로 올립니다. 병합하지 않고 올리면 승인 버튼을 눌러도 되돌리지 못합니다. 병합한 뒤 `git pull` 합니다.

## 2. 올리기

- [ ] GitHub Actions 가 아니라 **노트북에서** 올립니다. 올린 사용자와 그 노트북의 IP 가 클러스터에 허용되기 때문입니다. Actions 로 올리면 노트북의 `kubectl` 이 막힐 수 있습니다.

```sh
terraform/eks.sh up
aws eks update-kubeconfig --region ap-northeast-2 --name maemusae
kubectl get nodes -L role        # app, ops, platform 노드가 모두 Ready
```

장소를 옮겨 IP 가 바뀌면 `kubectl` 이 응답하지 않습니다. `terraform/eks.sh up` 을 다시 실행하면 새 IP 로 바뀝니다.

## 3. DB 역할 만들기 (처음 한 번)

이것을 하기 전에는 `ops-migrate` 가 실패하고 OPS 가 뜨지 않습니다. `OpsApiDown` 경보가 Discord 에 와도 이 단계까지는 정상입니다.

- [ ] SQL 을 실행합니다. 다시 실행해도 결과는 같습니다.

```sh
terraform -chdir=terraform/envs/dev/10-base init -input=false -reconfigure -backend-config=backend.hcl \
  -backend-config="bucket=maemusae-tfstate-$TF_VAR_aws_account_id"
```

이어서 [architecture.md 의 "ops DB 역할 만들기"](architecture.md#ops-db-역할-만들기) 명령을 그대로 실행합니다. 마지막 줄들에 `ERROR` 가 없어야 합니다.

- [ ] ops 앱을 다시 sync 합니다. 실패한 sync 는 스스로 다시 돌지 않습니다.

```sh
kubectl -n argocd patch application ops --type merge -p '{"operation":{"sync":{}}}'
```

- [ ] 매무새 LiteLLM 의 DB 도 만듭니다. 이것을 하기 전에는 `maemusae` 의 `litellm` Pod 가 뜨지 않고 매무새의 AI 분석이 실패합니다. 로그인 같은 나머지 기능은 됩니다. 마지막 줄들에 `ERROR` 가 없어야 합니다.

```sh
dbs="$(terraform -chdir=terraform/envs/dev/10-base output -json databases)"
{
  aws secretsmanager get-secret-value --secret-id "$(jq -r .service.master_secret_arn <<<"$dbs")" --query SecretString --output text | jq -r .password
  cat terraform/sql/service-db-roles.sql
} | kubectl run service-db-roles --rm -i --restart=Never --image=postgres:17 \
  --overrides='{"apiVersion":"v1","spec":{"nodeSelector":{"role":"app"},"tolerations":[{"key":"role","operator":"Equal","value":"app","effect":"NoSchedule"}]}}' \
  --env PGHOST="$(jq -r .service.address <<<"$dbs")" --env PGUSER=maemusae --env PGDATABASE=service --env PGSSLMODE=require \
  -- sh -c 'read -r PGPASSWORD && export PGPASSWORD && exec psql'
kubectl -n maemusae rollout restart deploy/litellm
```

## 4. 떠 있는지 확인

- [ ] Argo CD 앱이 모두 `Synced`, `Healthy` 입니다.

```sh
kubectl -n argocd get applications
```

- [ ] OPS 가 모두 떴습니다. `ops-api` 1개, `ops-worker` 2개, `ops-approvals` 1개, `redis` 1개가 `Running`, `ops-migrate` 가 `Completed` 입니다.

```sh
kubectl -n watchnyang get pods
kubectl get externalsecrets -A                   # 모두 SecretSynced
kubectl -n watchnyang logs deploy/ops-approvals --tail=20
kubectl -n watchnyang exec deploy/ops-api -- python -c \
  "import urllib.request as u; print(u.urlopen('http://localhost:8000/readyz').read().decode())"
```

- [ ] 매무새 `api` 는 허용한 곳에서만 닿습니다. 첫 줄은 200 이고, 둘째 줄은 시간 초과로 실패해야 합니다.

```sh
curl -s -o /dev/null -w '%{http_code}\n' https://maemusae.watchnyang.click/
kubectl -n watchnyang exec deploy/ops-api -- python -c \
  "import urllib.request as u; u.urlopen('http://api.maemusae.svc:8000/health', timeout=5)"
```

- [ ] 매무새 LiteLLM 이 떴고 가상 키가 등록됐습니다. 로그에 `"key_alias": "maemusae", "status": 200` 이 나옵니다.

```sh
kubectl -n maemusae rollout status deploy/litellm --timeout=5m
kubectl -n maemusae logs job/litellm-keys
```

- [ ] worker 가 Loki 를 읽습니다. 숫자가 나오고 120 아래면 정상입니다. 뜬 뒤 2~3분 걸립니다.

```sh
kubectl -n watchnyang exec deploy/ops-api -- python -c \
  "import urllib.request as u; print(*[l for l in u.urlopen('http://localhost:8000/metrics').read().decode().splitlines() if l.startswith('loki_sweep_age')])"
```

## 5. Alertmanager 중단 경보 확인

`eks.sh up` 이 끝날 때 첫 신호를 한 번 대신 보냅니다. 그래서 경보가 `OK` 인 것만으로는 부족하고, Alertmanager 가 신호를 계속 보내는지 봐야 합니다.

- [ ] 올린 지 20분 뒤, 최근 5분 구간들의 값이 2 이상입니다.

```sh
aws cloudwatch get-metric-statistics --namespace AWS/SNS --metric-name NumberOfMessagesPublished \
  --dimensions Name=TopicName,Value=maemusae-alertmanager-heartbeat --period 300 --statistics Sum \
  --start-time "$(python3 -c 'import datetime as d; print((d.datetime.now(d.timezone.utc)-d.timedelta(minutes=30)).isoformat())')" \
  --end-time "$(python3 -c 'import datetime as d; print(d.datetime.now(d.timezone.utc).isoformat())')" \
  --query 'sort_by(Datapoints,&Timestamp)[].[Timestamp,Sum]' --output text
```

- [ ] 경보가 `OK`, `True` 이고 Discord 와 메일에 OK 알림이 한 번 왔습니다.

```sh
aws cloudwatch describe-alarms --alarm-names maemusae-alertmanager-heartbeat \
  --query 'MetricAlarms[0].[StateValue,ActionsEnabled]' --output text
```

신호가 없으면 Alertmanager 로그에서 `sns` 오류를 봅니다.

```sh
kubectl -n monitoring logs alertmanager-kube-prometheus-stack-alertmanager-0 -c alertmanager | grep -i sns
```

## 6. 롤백 한 번 해 보기

2026-12-14 에 롤백 App(`watchnyang-rollback`)이 되돌림 PR #81 을 직접 열고 merge 한 것을 확인했습니다. 새 환경에서 다시 확인할 때 아래대로 합니다. web 을 예전 이미지로 바꾼 뒤 봇이 지금 이미지로 되돌리게 합니다. 끝나면 지금과 같은 상태가 됩니다. 시험하는 동안 매무새 화면은 잠시 12월 8일 버전입니다. 팀에 먼저 알립니다.

- [ ] web 을 예전 이미지로 바꾸는 PR 을 만들고 merge 합니다.

```sh
git switch main && git pull && git switch -c test/rollback-web
OLD=sha256:ec3370e57d14e844f6e3b1e4ff79c0503a9879a265721f5285b6bdc7726c5269
perl -pi -e "s/^(web: \S+\@)sha256:\w+/\${1}$OLD/" gitops/apps/images.yaml
git diff                          # web 한 줄만 바뀌어야 한다
git commit -am "test: 롤백 확인용으로 web 을 예전 이미지로" && git push -u origin test/rollback-web
gh pr create --fill && gh pr checks --watch && gh pr merge --merge
```

- [ ] web 이 예전 이미지로 바뀌면 시험 경보를 보냅니다. **커밋하고 30분 안에** 해야 롤백 버튼이 붙습니다. 시간은 merge 가 아니라 커밋한 때부터 셉니다.

```sh
kubectl -n maemusae get deploy web -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}'
kubectl -n monitoring exec alertmanager-kube-prometheus-stack-alertmanager-0 -c alertmanager -- \
  amtool alert add MaemusaeUnhandledException namespace=maemusae app=web severity=critical \
  --annotation=summary="롤백 시험입니다. 실제 장애가 아닙니다" --alertmanager.url=http://localhost:9093
```

- [ ] Discord 장애 채널에 롤백 버튼이 붙은 메시지가 옵니다. 승인 역할(풀스택, 인프라, 보안)을 가진 사람이 누릅니다.
- [ ] 봇이 INFRA 에 PR 을 열고 바로 merge 합니다. `web` 한 줄만 바뀌고, 몇 분 뒤 web 이 원래 이미지로 돌아옵니다.

```sh
gh pr list --state merged --limit 3
git switch main && git pull && grep '^web:' gitops/apps/images.yaml      # sha256:f3611e38 로 시작
kubectl -n maemusae get deploy web -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}'
```

봇이 되돌리지 못하면 `kubectl -n watchnyang logs deploy/ops-approvals` 를 보고, web 을 바꾼 PR 을 GitHub 에서 Revert 해 원래대로 돌립니다.

## 7. 끝낼 때

- [ ] 17:30 에 자동으로 내려갑니다. 먼저 끝났으면 직접 내립니다. 마지막에 `leftovers: 0` 이 나와야 합니다.

```sh
terraform/eks.sh down
```

### 더 오래 켜 두려면

그날만 최대 22:00 까지 늘어납니다.

```sh
gh variable set EKS_HOLD_UNTIL --body "$(TZ=Asia/Seoul date +%F)T21:00"
```

## 막힐 때

| 증상 | 먼저 볼 것 |
| --- | --- |
| `kubectl` 이 응답하지 않거나 시간 초과 | IP 가 바뀌었습니다. `terraform/eks.sh up` 을 다시 실행합니다 |
| `kubectl` 이 `Unauthorized` | 클러스터를 올린 AWS 사용자와 지금 사용자가 다릅니다. `aws sts get-caller-identity` 를 봅니다 |
| `ops-migrate` 실패 | 3번을 했는지 봅니다. `kubectl -n watchnyang logs job/ops-migrate` |
| ExternalSecret 이 `SecretSyncedError` | 그 비밀의 값이 비었거나 JSON 키 이름이 다릅니다. `kubectl -n watchnyang describe externalsecret <이름>` |
| 롤백 버튼이 없음 | 커밋한 지 30분이 넘었거나 앱이 `web`, `api` 가 아닙니다 |
