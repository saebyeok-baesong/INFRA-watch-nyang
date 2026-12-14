#!/usr/bin/env bash
set -euo pipefail

export AWS_PROFILE="${AWS_PROFILE:-watchnyang}" AWS_REGION="${AWS_REGION:-ap-northeast-2}" AWS_PAGER=""
CLUSTER=maemusae
ZONE=watchnyang.click
DOMAIN="maemusae.$ZONE"
OUT="${EVIDENCE_DIR:-$HOME/watchnyang-evidence/$(date +%Y%m%d-%H%M%S)}"
KUBECONFIG="$(mktemp)"
export KUBECONFIG
PF=""
trap '[[ -z "$PF" ]] || kill "$PF" 2>/dev/null || true; rm -f "$KUBECONFIG"' EXIT
trap 'exit 130' INT TERM
fails=0

check() {
  local name="$1" want="$2" got="$3"
  if [[ "$got" == "$want" ]]; then echo "ok    $name: $got"; else echo "FAIL  $name: want $want, got $got"; fails=$((fails + 1)); fi
}
code() { curl -sS -o /dev/null -m 15 -w '%{http_code}' "$@" 2>/dev/null || true; }
kube() { aws eks update-kubeconfig --name "$CLUSTER" --kubeconfig "$KUBECONFIG" >/dev/null; }
ready() { kubectl -n "$1" get deploy "$2" -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true; }
app() { kubectl -n argocd get application "$1" -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null || true; }
owner_txt() {
  local zone
  zone="$(aws route53 list-hosted-zones-by-name --dns-name "$ZONE" --query 'HostedZones[0].Id' --output text)"
  aws route53 list-resource-record-sets --hosted-zone-id "$zone" \
    --query "length(ResourceRecordSets[?Type=='TXT' && contains(join('', ResourceRecords[].Value), 'external-dns/owner=$CLUSTER')])" --output text
}

doctor() {
  check cluster ACTIVE "$(aws eks describe-cluster --name "$CLUSTER" --query cluster.status --output text 2>/dev/null || echo NONE)"
  [[ $fails -eq 0 ]] || return 0
  kube
  check nodes 2 "$(kubectl get nodes --no-headers | awk '$2=="Ready"' | wc -l | tr -d ' ')"
  check "argocd root" Synced/Healthy "$(app root)"
  check "argocd traefik" Synced/Healthy "$(app traefik)"
  echo "info  argocd maemusae: $(app maemusae)"
  check api 1 "$(ready maemusae api)"
  check web 1 "$(ready maemusae web)"
  check "ExternalDNS owner TXT exists" yes "$([[ "$(owner_txt)" -gt 0 ]] && echo yes || echo no)"
}

site() {
  check "https /" 200 "$(code "https://$DOMAIN/")"
  check "https /api/auth/terms" 200 "$(code "https://$DOMAIN/api/auth/terms")"
  check "http redirects" 301 "$(code "http://$DOMAIN/")"
  check "public /metrics has no api metrics" 0 "$(curl -sS -m 15 "https://$DOMAIN/metrics" | grep -c http_requests_total || true)"
}

tunnel() {
  kube
  case "${1:-}" in
    argocd) kubectl -n argocd port-forward svc/argocd-server 8443:443 & ;;
    traefik-metrics) kubectl -n traefik port-forward deploy/traefik 9100:9100 & ;;
    api-metrics) kubectl -n maemusae port-forward svc/api 18001:8000 & ;;
    *) echo "usage: verify.sh tunnel argocd|traefik-metrics|api-metrics" >&2; exit 2 ;;
  esac
  PF=$!
  wait "$PF"
}

probe() {
  local name="$1" url="$2"
  shift 2
  "$@" >/dev/null 2>&1 &
  PF=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    [[ "$(code -k "$url")" == 200 ]] && break
    sleep 1
  done
  check "$name" 200 "$(code -k "$url")"
  kill "$PF" 2>/dev/null || true
  wait "$PF" 2>/dev/null || true
  PF=""
}

observe() {
  kube
  probe "argocd ui" https://127.0.0.1:28443/ kubectl -n argocd port-forward svc/argocd-server 28443:443
  probe "traefik metrics" http://127.0.0.1:29100/metrics kubectl -n traefik port-forward deploy/traefik 29100:9100
  probe "api metrics" http://127.0.0.1:28000/metrics kubectl -n maemusae port-forward svc/api 28000:8000
}

evidence() {
  mkdir -p "$OUT"
  { doctor; site; observe; } 2>&1 | tee "$OUT/checks.txt"
  kube
  kubectl get nodes -o wide >"$OUT/nodes.txt"
  kubectl -n argocd get applications >"$OUT/applications.txt"
  kubectl -n maemusae get pods,job,externalsecret >"$OUT/maemusae.txt"
  curl -sS -D "$OUT/site-headers.txt" -o "$OUT/site.html" -m 15 "https://$DOMAIN/"
  echo "evidence: $OUT"
  ! grep -q '^FAIL' "$OUT/checks.txt"
}

case "${1:-}" in
  doctor | site | observe) "$1"; [[ $fails -eq 0 ]] ;;
  evidence) evidence ;;
  tunnel) tunnel "${2:-}" ;;
  *) echo "usage: verify.sh doctor|site|observe|evidence|tunnel <name>" >&2; exit 2 ;;
esac
