#!/usr/bin/env bash
# 20-eks, 30-platform 층을 코어타임에만 띄우는 도우미. 사용법은 README.md
# 수동 실행과 GitHub Actions 스케줄(.github/workflows/eks.yml)이 같은 함수를 부른다.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_DIR="$DIR/envs/${ENV:-dev}"
BASE="$ENV_DIR/10-base"
EKS="$ENV_DIR/20-eks"
PLATFORM="$ENV_DIR/30-platform"
NAME="${NAME:-maemusae}"
REGION="${AWS_REGION:-ap-northeast-2}"
# service, ops RDS 둘 다 코어타임에만 켠다. 클러스터가 없는 시간에는 두 DB 를 쓰는 앱도 없다
DBS=("$NAME-service" "watchnyang-ops")

# 코어타임(KST). UP_AT 은 eks.yml 의 올리기 cron 과 같은 시각이어야 한다
UP_AT="${UP_AT:-13:40}"
CORE_END="${CORE_END:-17:30}"
HOLD_MAX="${HOLD_MAX:-22:00}"

usage() {
  cat >&2 <<'USAGE'
usage:
  eks.sh up                 (평일만) RDS 2대 시작 -> 20-eks apply -> 노드 Ready -> 30-platform apply
  eks.sh down               Argo CD 앱 삭제 -> LoadBalancer, PVC, ExternalDNS 레코드 정리 -> 30-platform, 20-eks destroy -> RDS 2대 정지 -> leftovers
  eks.sh drain              KUBECONFIG 클러스터에서 down 의 클러스터 안 정리만 한다
  eks.sh leftovers          코어타임 층 리소스가 남았는지 확인한다 (남으면 exit 1)
  eks.sh sweep              코어타임 밖이고 코어타임 층이나 켜진 RDS 가 남아 있으면 down (몇 번 돌아도 같은 상태로 수렴)
  eks.sh keep-up <요일1-7> <HH:MM> <YYYY-MM-DD> [hold]   지금 클러스터를 유지할 시간인지 (0 = 유지)
  eks.sh connect argocd|grafana|db-service|db-ops   비밀번호를 클립보드에 넣고 포트포워딩을 연다 (Ctrl-C 로 닫는다)
USAGE
  exit 2
}

log() { echo "eks.sh: $*" >&2; }
die() { log "$*"; exit 1; }

account_id() {
  [[ -n "${TF_VAR_aws_account_id:-}" ]] || TF_VAR_aws_account_id="$(aws sts get-caller-identity --query Account --output text)"
  export TF_VAR_aws_account_id
}

tf_init() {
  account_id
  terraform -chdir="$1" init -input=false -reconfigure -backend-config=backend.hcl \
    -backend-config="bucket=$NAME-tfstate-$TF_VAR_aws_account_id" >/dev/null
}
caller_cidr() { echo "$(curl -fsS https://checkip.amazonaws.com | tr -d '[:space:]')/32"; }

cluster_status() {
  aws eks describe-cluster --region "$REGION" --name "$NAME" --query cluster.status --output text 2>/dev/null || echo NONE
}

# 실행하는 곳(맥, GitHub Actions 러너)의 IP 가 공개 엔드포인트 허용 목록에 없으면 더하고 반영될 때까지 기다린다
ensure_endpoint_access() {
  local me cidrs id status
  me="$(caller_cidr)"
  cidrs="$(aws eks describe-cluster --region "$REGION" --name "$NAME" \
    --query 'cluster.resourcesVpcConfig.publicAccessCidrs' --output text | tr '\t' ',')"
  [[ ",$cidrs," == *",$me,"* ]] && return
  log "adding $me to endpoint allow list ($cidrs)"
  id="$(aws eks update-cluster-config --region "$REGION" --name "$NAME" \
    --resources-vpc-config "publicAccessCidrs=$cidrs,$me" --query update.id --output text)"
  while status="$(aws eks describe-update --region "$REGION" --name "$NAME" --update-id "$id" --query update.status --output text)"; [[ "$status" == InProgress ]]; do
    sleep 15
  done
  [[ "$status" == Successful ]] || die "endpoint update $id: $status"
}

db_status() {
  aws rds describe-db-instances --region "$REGION" --db-instance-identifier "$1" \
    --query 'DBInstances[0].DBInstanceStatus' --output text
}

# RDS 는 코어타임에만 켠다. 지금 상태를 먼저 읽고 다를 때만 바꿔서 up, down, sweep 을 다시 돌려도 같은 상태가 된다.
# 두 대를 먼저 모두 시작시키고 나서 기다려, 기다리는 시간이 한 대분으로 끝나게 한다
dbs_up() {
  local db status
  for db in "${DBS[@]}"; do
    status="$(db_status "$db")"
    # 정지 중에는 시작 요청이 실패한다
    while [[ "$status" == stopping ]]; do
      sleep 15
      status="$(db_status "$db")"
    done
    if [[ "$status" == stopped ]]; then
      log "starting $db"
      aws rds start-db-instance --region "$REGION" --db-instance-identifier "$db" >/dev/null
    fi
  done
  for db in "${DBS[@]}"; do
    aws rds wait db-instance-available --region "$REGION" --db-instance-identifier "$db"
  done
}

dbs_down() {
  local db
  for db in "${DBS[@]}"; do
    case "$(db_status "$db")" in
      stopped | stopping) continue ;;
    esac
    # available 이 아닐 때(시작 중, 백업 중)는 정지 요청이 실패한다
    aws rds wait db-instance-available --region "$REGION" --db-instance-identifier "$db"
    log "stopping $db"
    aws rds stop-db-instance --region "$REGION" --db-instance-identifier "$db" >/dev/null
  done
}

kubeconfig() {
  # 운영자의 ~/.kube/config 를 건드리지 않는다
  KUBECONFIG="$(mktemp)"
  export KUBECONFIG
  aws eks update-kubeconfig --region "$REGION" --name "$NAME" --kubeconfig "$KUBECONFIG" >/dev/null
}

# Alertmanager 중단 경보(10-base heartbeat.tf)는 클러스터가 떠 있어야 하는 동안에만 알린다.
# 켤 때 첫 신호를 대신 보낸다. Alertmanager 가 끝내 뜨지 않아도 20분 뒤 신호가 끊겨 경보가 울린다
heartbeat_on() {
  aws sns publish --region "$REGION" --topic-arn "arn:aws:sns:$REGION:$TF_VAR_aws_account_id:$NAME-alertmanager-heartbeat" \
    --subject heartbeat --message "eks.sh up" >/dev/null
  aws cloudwatch enable-alarm-actions --region "$REGION" --alarm-names "$NAME-alertmanager-heartbeat"
}

# 끄지 못해도 정리는 이어 간다. 클러스터를 남기는 것보다 잘못 온 경보 하나가 낫다
heartbeat_off() {
  aws cloudwatch disable-alarm-actions --region "$REGION" --alarm-names "$NAME-alertmanager-heartbeat" ||
    log "could not disable $NAME-alertmanager-heartbeat alarm"
}

up() {
  local start=$SECONDS
  (($(TZ=Asia/Seoul date +%u) <= 5)) || die "weekend: core time is weekdays only"
  dbs_up
  tf_init "$EKS"
  terraform -chdir="$EKS" apply -input=false -auto-approve -lock-timeout=5m -var "caller_cidr=$(caller_cidr)"
  kubeconfig
  kubectl wait --for=condition=Ready nodes --all --timeout=10m
  tf_init "$PLATFORM"
  terraform -chdir="$PLATFORM" apply -input=false -auto-approve -lock-timeout=5m
  kubectl get nodes -L role
  heartbeat_on
  log "up took $((SECONDS - start))s"
  terraform -chdir="$EKS" output
}

# 10-base 의 output. Route53 영역 ID 처럼 코어타임 층이 지워진 뒤에도 필요한 값을 읽는다
base_output() {
  tf_init "$BASE"
  terraform -chdir="$BASE" output -raw "$1"
}

# ExternalDNS(policy=sync)가 지운 Service 의 레코드를 다음 동기화에서 지운다. 30-platform 을 지우기 전에 끝나야 한다
dns_records() {
  local zone="$1"
  aws route53 list-resource-record-sets --hosted-zone-id "$zone" \
    --query "ResourceRecordSets[?Type=='TXT' && contains(join('', ResourceRecords[].Value), 'external-dns/owner=$NAME')].Name" --output text
}

wait_dns_records() {
  local zone deadline=$((SECONDS + 600))
  zone="$(base_output route53_zone_id)"
  [[ -n "$zone" ]] || return 0
  while [[ -n "$(dns_records "$zone")" ]]; do
    ((SECONDS < deadline)) || die "external-dns records still in $zone after 10m"
    sleep 15
  done
}

# Terraform 밖에서 생긴 AWS 리소스(ALB, EBS)를 남기지 않게 지운다. ALB 는 LB Controller 가 살아 있을 때 지워야 따라 지워진다
drain() {
  if kubectl get crd applications.argoproj.io >/dev/null 2>&1; then
    # Argo CD 가 지운 Service 를 되살리지 않게 앱부터 지운다.
    # root(app-of-apps)를 먼저 지운다. 남아 있으면 selfHeal 이 먼저 지운 자식 앱을 다시 만든다
    kubectl delete application root -n argocd --ignore-not-found --timeout=5m
    kubectl delete applications --all -n argocd --wait=false
    local deadline=$((SECONDS + 900))
    while [[ -n "$(kubectl get applications -n argocd -o name)" ]]; do
      ((SECONDS < deadline)) || die "argocd applications still exist after 15m"
      # Argo CD 는 동기화 중인 앱을 지우지 않는다. 끝나지 않는 동기화가 삭제를 막지 않게 끝낸다
      kubectl get applications -n argocd -o json |
        jq -r '.items[] | select(.status.operationState.phase == "Running") | .metadata.name' |
        while read -r app; do
          kubectl patch application "$app" -n argocd --type merge -p '{"status":{"operationState":{"phase":"Terminating"}}}' >/dev/null
        done
      sleep 10
    done
  fi
  # finalizer 는 External Secrets 컨트롤러가 살아 있어야 풀린다
  if kubectl get crd externalsecrets.external-secrets.io >/dev/null 2>&1; then
    kubectl delete externalsecrets.external-secrets.io --all -A --timeout=2m
  fi
  kubectl get svc -A -o json |
    jq -r '.items[] | select(.spec.type == "LoadBalancer") | "\(.metadata.namespace) \(.metadata.name)"' |
    while read -r ns svc; do kubectl delete svc -n "$ns" "$svc" --timeout=5m; done
  # ALB 는 LB Controller 가 Ingress 를 지울 때 지운다
  kubectl delete ingress --all -A --timeout=5m
  # StatefulSet 의 PVC 는 Argo CD 가 지우지 않는다. EBS CSI 가 볼륨을 지울 때까지 PV 를 기다린다.
  # Retain PV(10-base 의 Prometheus 볼륨)는 지워지지 않고 Released 로 남으므로 기다리지 않는다
  kubectl delete pvc --all -A --timeout=10m
  local pvs
  pvs="$(kubectl get pv -o json | jq -r '.items[] | select(.spec.persistentVolumeReclaimPolicy == "Delete") | "pv/\(.metadata.name)"')"
  [[ -z "$pvs" ]] || kubectl wait --for=delete $pvs --timeout=10m
  wait_dns_records
}

down() {
  local start=$SECONDS status
  heartbeat_off
  status="$(cluster_status)"
  tf_init "$PLATFORM"
  if [[ "$status" == ACTIVE ]]; then
    ensure_endpoint_access
    kubeconfig
    drain
    terraform -chdir="$PLATFORM" destroy -input=false -auto-approve -lock-timeout=5m
  else
    # Helm 릴리스는 클러스터와 함께 사라졌다. 닿을 수 없는 클러스터에 destroy 를 부르지 않고 state 만 비운다
    log "cluster status $status: skipping in-cluster cleanup"
    terraform -chdir="$PLATFORM" state list | while read -r addr; do
      terraform -chdir="$PLATFORM" state rm -lock-timeout=5m "$addr" >/dev/null
    done
  fi
  tf_init "$EKS"
  terraform -chdir="$EKS" destroy -input=false -auto-approve -lock-timeout=5m -var "caller_cidr=$(caller_cidr)"
  dbs_down
  log "down took $((SECONDS - start))s"
  leftovers
}

leftovers() {
  local found=() arns arn state
  # 조회가 실패하면 "0개"로 읽지 않고 멈춘다. && 와 pipefail 이 실패를 넘긴다
  arns="$(
    {
      aws resourcegroupstaggingapi get-resources --region "$REGION" --tag-filters "Key=Project,Values=$NAME" Key=Layer,Values=eks \
        --query 'ResourceTagMappingList[].ResourceARN' --output text &&
        aws resourcegroupstaggingapi get-resources --region "$REGION" --tag-filters "Key=elbv2.k8s.aws/cluster,Values=$NAME" \
          --query 'ResourceTagMappingList[].ResourceARN' --output text &&
        aws resourcegroupstaggingapi get-resources --region "$REGION" --tag-filters "Key=kubernetes.io/cluster/$NAME" \
          --query 'ResourceTagMappingList[].ResourceARN' --output text &&
        # VPC CNI 가 만든 ENI 는 Project 태그가 없다
        aws ec2 describe-network-interfaces --region "$REGION" --filters "Name=tag:cluster.k8s.amazonaws.com/name,Values=$NAME" \
          --query 'NetworkInterfaces[].NetworkInterfaceId' --output text
    } | tr '\t' '\n' | sort -u
  )" || die "listing resources failed"
  while read -r arn; do
    [[ -n "$arn" ]] || continue
    # 종료된 인스턴스, 삭제된 NAT 와 볼륨은 destroy 뒤에도 한동안 태그 API 에 남는다. EC2 기록이 먼저 지워지면 조회 결과가 비어 있다
    case "$arn" in
      *:instance/i-*)
        state="$(aws ec2 describe-instances --region "$REGION" --instance-ids "${arn##*/}" \
          --query 'Reservations[].Instances[].State.Name' --output text 2>&1 || true)"
        [[ -z "$state" || "$state" == terminated || "$state" == *InvalidInstanceID.NotFound* ]] && continue ;;
      *:natgateway/nat-*)
        state="$(aws ec2 describe-nat-gateways --region "$REGION" --nat-gateway-ids "${arn##*/}" \
          --query 'NatGateways[].State' --output text 2>&1 || true)"
        [[ -z "$state" || "$state" == deleted || "$state" == *NotFound* ]] && continue ;;
      *:volume/vol-*)
        state="$(aws ec2 describe-volumes --region "$REGION" --volume-ids "${arn##*/}" \
          --query 'Volumes[].State' --output text 2>&1 || true)"
        [[ -z "$state" || "$state" == *InvalidVolume.NotFound* ]] && continue ;;
    esac
    found+=("$arn")
  done <<<"$arns"
  log "leftovers: ${#found[@]}"
  [[ ${#found[@]} -eq 0 ]] || { printf '%s\n' "${found[@]}"; return 1; }
}

# 0 = 유지할 시간. 평일 UP_AT 부터 CORE_END 까지. hold 는 오늘 날짜의 "YYYY-MM-DDTHH:MM" 일 때만 HOLD_MAX 까지 연장한다
keep_up() {
  local dow="$1" now="$2" today="$3" hold="${4:-}" end="$CORE_END"
  if [[ "$hold" =~ ^${today}T([0-2][0-9]:[0-5][0-9])$ ]]; then
    local h="${BASH_REMATCH[1]}"
    [[ "$h" > "$HOLD_MAX" ]] && h="$HOLD_MAX"
    [[ "$h" > "$end" ]] && end="$h"
  fi
  ((dow <= 5)) && [[ ! "$now" < "$UP_AT" && "$now" < "$end" ]]
}

sweep() {
  if keep_up "$(TZ=Asia/Seoul date +%u)" "$(TZ=Asia/Seoul date +%H:%M)" "$(TZ=Asia/Seoul date +%F)" "${EKS_HOLD_UNTIL:-}"; then
    log "inside core time (hold: ${EKS_HOLD_UNTIL:-none}), keeping cluster"
  elif leftovers >/dev/null && [[ "$(cluster_status)" == NONE ]]; then
    dbs_down
    log "outside core time, nothing left"
  else
    down
  fi
}

secret_to_clipboard() {
  if command -v pbcopy >/dev/null; then
    tr -d '\n' | pbcopy
    log "password copied to clipboard"
  else
    cat >/dev/null
    log "pbcopy not found: aws secretsmanager get-secret-value --secret-id $1"
  fi
}

connect() {
  local target=$1 db secret node
  aws eks update-kubeconfig --region "$REGION" --name "$NAME" >/dev/null || die "cluster $NAME is not up"
  case "$target" in
    argocd)
      aws secretsmanager get-secret-value --region "$REGION" --secret-id "$NAME/argocd" --query SecretString --output text | secret_to_clipboard "$NAME/argocd"
      log "https://localhost:18443  user admin"
      exec kubectl -n argocd port-forward svc/argocd-server 18443:443 ;;
    grafana)
      aws secretsmanager get-secret-value --region "$REGION" --secret-id "$NAME/grafana" --query SecretString --output text | secret_to_clipboard "$NAME/grafana"
      log "http://localhost:13000  user admin"
      exec kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 13000:80 ;;
    db-service | db-ops)
      local db="$NAME-service" database=service port=15432 role=app
      [[ $target == db-ops ]] && db=watchnyang-ops database=watchnyang port=15433 role=ops
      read -r host secret < <(aws rds describe-db-instances --region "$REGION" --db-instance-identifier "$db" \
        --query 'DBInstances[0].[Endpoint.Address,MasterUserSecret.SecretArn]' --output text)
      node="$(aws ec2 describe-instances --region "$REGION" \
        --filters Name=instance-state-name,Values=running "Name=tag:eks:cluster-name,Values=$NAME" "Name=tag:eks:nodegroup-name,Values=$role" \
        --query 'Reservations[0].Instances[0].InstanceId' --output text)"
      # RDS 보안 그룹이 그 DB 를 쓰는 노드그룹(service 는 app, ops 는 ops)에서만 받으므로 그 노드를 거친다
      [[ $node == i-* ]] || die "no $role node: DB is reachable only while the cluster is up"
      # RDS 가 7일마다 바꾸는 마스터 비밀번호. DBeaver 에 저장하지 않고 접속할 때마다 붙여 넣는다
      aws secretsmanager get-secret-value --region "$REGION" --secret-id "$secret" --query SecretString --output text | jq -r .password | secret_to_clipboard "$secret"
      log "localhost:$port  user maemusae  database $database  sslmode require"
      exec aws ssm start-session --region "$REGION" --target "$node" --document-name AWS-StartPortForwardingSessionToRemoteHost \
        --parameters "{\"host\":[\"$host\"],\"portNumber\":[\"5432\"],\"localPortNumber\":[\"$port\"]}" ;;
    *) usage ;;
  esac
}

case "${1:-}" in
  up) [[ $# -eq 1 ]] || usage; up ;;
  down) [[ $# -eq 1 ]] || usage; down ;;
  drain) [[ $# -eq 1 ]] || usage; drain ;;
  leftovers) [[ $# -eq 1 ]] || usage; leftovers ;;
  sweep) [[ $# -eq 1 ]] || usage; sweep ;;
  keep-up) [[ $# -ge 4 ]] || usage; keep_up "$2" "$3" "$4" "${5:-}" ;;
  connect) [[ $# -eq 2 ]] || usage; connect "$2" ;;
  *) usage ;;
esac
