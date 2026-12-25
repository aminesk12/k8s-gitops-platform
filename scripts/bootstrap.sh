#!/usr/bin/env bash
# Create a local cluster, install Argo CD, and hand everything else over to Git.
# Usage: scripts/bootstrap.sh [git revision] [image archive to preload]
set -euo pipefail
cd "$(dirname "$0")/.."
revision="${1:-main}"
archive="${2:-}"

if ! kind get clusters | grep -qx gitops; then
  kind create cluster --config scripts/kind.yaml
fi
kubectl config use-context kind-gitops
if [ -n "$archive" ]; then kind load image-archive "$archive" --name gitops; fi

kubectl apply --server-side --force-conflicts -k argocd/install
for d in argocd-repo-server argocd-server argocd-redis argocd-applicationset-controller; do
  kubectl -n argocd rollout status deployment/$d --timeout=300s
done
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=300s

sed -e "s/targetRevision: main/targetRevision: \"$revision\"/" \
    -e "s/value: main/value: \"$revision\"/" argocd/root.yaml | kubectl apply -f -
echo "Argo CD now deploys revision $revision. Follow it with: kubectl -n argocd get applications -w"
