#!/usr/bin/env bash
# Prove the platform works on a running cluster. Fails on the first broken promise.
set -euo pipefail
step() { echo; echo "=== $*"; }
retry() { local n=$1; shift; for _ in $(seq "$n"); do if "$@"; then return 0; fi; sleep 5; done; echo "gave up: $*"; return 1; }
forward() { kubectl -n "$1" port-forward "$2" "$3" >/dev/null & sleep 4; }
trap 'kill $(jobs -p) 2>/dev/null || true' EXIT
trap 'echo "FAILED at line $LINENO: $BASH_COMMAND"' ERR

step "Argo CD brings every application to Synced and Healthy"
all_healthy() {
  local s; s=$(kubectl -n argocd get applications -o jsonpath='{range .items[*]}{.metadata.name}={.status.sync.status}/{.status.health.status}{"\n"}{end}')
  [ "$(echo "$s" | grep -c .)" = 6 ] && ! echo "$s" | grep -v '=Synced/Healthy$' >/dev/null
}
retry 180 all_healthy || { kubectl -n argocd get applications; exit 1; }
kubectl -n argocd get applications

step "The API answers in dev and prod"
forward headway-dev svc/headway-api 8001:80
forward headway-prod svc/headway-api 8002:80
body='{"line":"Metro 4","passages":["2026-12-01T08:00:00Z","2026-12-01T08:05:00Z","2026-12-01T08:10:00Z","2026-12-01T08:25:00Z"]}'
for port in 8001 8002; do
  answer=$(curl -fsS "localhost:$port/v1/headways" -H 'content-type: application/json' -d "$body")
  echo "$answer"
  [[ "$answer" == *'"irregular_gaps":1'* ]]
done
[[ "$(curl -fsS localhost:8002/)" == *'"environment":"prod"'* ]]

step "Argo CD undoes a manual change"
kubectl -n headway-dev scale deployment/headway-api --replicas=3
kubectl -n headway-dev set env deployment/headway-api APP_ENVIRONMENT=hacked
reverted() { [ "$(kubectl -n headway-dev get deploy headway-api -o jsonpath='{.spec.replicas}{.spec.template.spec.containers[0].env[0].value}')" = "1dev" ]; }
retry 30 reverted

step "Kubernetes refuses a pod that is not hardened"
refusal=$(kubectl -n headway-prod run bad --image=busybox 2>&1 || true)
echo "$refusal"
[[ "$refusal" == *'violates PodSecurity "restricted'* ]]

step "The network policy blocks other namespaces"
kubectl create namespace intruder --dry-run=client -o yaml | kubectl apply -f -
image=$(kubectl -n headway-prod get deploy headway-api -o jsonpath='{.spec.template.spec.containers[0].image}')
connect() { # namespace, pod name, ip, port -> prints "connected" or "blocked"
  kubectl -n "$1" run "$2" --image="$image" --image-pull-policy=IfNotPresent --restart=Never --command -- python -c "
import socket
try: socket.create_connection(('$3', $4), 5); print('connected')
except OSError: print('blocked')" >/dev/null
  kubectl -n "$1" wait "pod/$2" --for=jsonpath='{.status.phase}'=Succeeded --timeout=60s >/dev/null
  kubectl -n "$1" logs "$2"
}
dns=$(kubectl -n kube-system get svc kube-dns -o jsonpath='{.spec.clusterIP}')
api=$(kubectl -n headway-prod get svc headway-api -o jsonpath='{.spec.clusterIP}')
[ "$(connect intruder control "$dns" 53)" = connected ]   # the probe itself works
result=$(connect intruder intruder "$api" 80); echo "$result"
[ "$result" = blocked ]
kubectl delete namespace intruder --wait=false

step "The autoscaler reads real CPU usage and keeps two pods in prod"
hpa_ready() { [ -n "$(kubectl -n headway-prod get hpa headway-api -o jsonpath='{.status.currentMetrics[0].resource.current.averageUtilization}')" ] &&
  [ "$(kubectl -n headway-prod get deploy headway-api -o jsonpath='{.status.readyReplicas}')" -ge 2 ]; }
retry 40 hpa_ready
kubectl -n headway-prod get hpa

step "Prometheus scrapes the API and loaded the alerts"
forward monitoring svc/monitoring-prometheus 9090:9090
query() { curl -fsS localhost:9090/api/v1/query --data-urlencode "query=$1" | jq -r '.data.result[0].value[1] // "0"'; }
scraped() { [ "$(query 'sum(up{namespace="headway-prod",service="headway-api"})')" -ge 2 ] && [ "$(query 'sum(http_requests_total{namespace="headway-prod",route="/v1/headways"})')" -ge 1 ]; }
retry 30 scraped
# A new rule has no health until its first evaluation, up to 30 s after loading
alerts_healthy() {
  local n; n=$(curl -fsS 'localhost:9090/api/v1/rules?type=alert' | jq '[.data.groups[] | select(.name | startswith("headway-api.")) | .rules[] | select(.health == "ok")] | length')
  echo "$n of 6 alerts healthy"; [ "$n" = 6 ]
}
retry 24 alerts_healthy

step "Every dashboard panel has data"
forward monitoring svc/grafana 3000:80
retry 12 curl -fsS -o /dev/null localhost:3000/api/dashboards/uid/headway-api
has_data() { [ "$(query "$1")" != "0" ] || [ "$2" = "Failed requests" ]; }
for _ in $(seq 20); do curl -fsS -o /dev/null localhost:8002/v1/headways -H 'content-type: application/json' -d "$body"; done
sleep 35
curl -fsS localhost:3000/api/dashboards/uid/headway-api | jq -r '.dashboard.panels[] | .title as $t | .targets[] | [$t, .expr] | @tsv' |
while IFS=$'\t' read -r title expr; do
  expr=$(printf '%s' "$expr" | sed -e 's/\$environment/prod/g' -e 's/\\"/"/g')
  retry 12 has_data "$expr" "$title" || { echo "no data: $title"; exit 1; }
  echo "ok $title"
done
echo; echo "All checks passed"
