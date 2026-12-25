# Kubernetes GitOps Platform

[![CI/CD](https://github.com/aminesk12/k8s-gitops-platform/actions/workflows/ci.yml/badge.svg)](https://github.com/aminesk12/k8s-gitops-platform/actions/workflows/ci.yml)

A small API deployed to dev and prod entirely through Git: nobody runs `kubectl apply` or `helm install` for it.

**Stack:** Kubernetes (kind) · Argo CD · Helm · GitHub Actions · Trivy · Prometheus · Grafana · FastAPI

```mermaid
flowchart LR
  P[Push to main] --> T[Test, scan,<br/>real cluster test]
  T --> R[(Image registry)]
  T -->|commits the new tag| D[environments/dev]
  D -->|reviewed pull request| E[environments/prod]
  D --> A{{Argo CD}}
  E --> A
  A --> K1[headway-dev]
  A --> K2[headway-prod]
  A --> M[Prometheus, Grafana]
```

The API measures how regular a transit line is from its passage times. It is deliberately simple: the subject of this repository is how it gets to production.

## Run it

You need Docker with about 6 GB of memory, [kind](https://kind.sigs.k8s.io) 0.33 or later, and kubectl.

```powershell
.\scripts\bootstrap.ps1      # Windows
```
```bash
./scripts/bootstrap.sh       # Linux, macOS
```

The script creates the cluster, installs Argo CD and applies **one** file, `argocd/root.yaml`. Argo CD creates the rest. Wait until all six applications are `Synced` and `Healthy`:

```bash
kubectl -n argocd get applications -w
```

| What | Command (keep it running) | Then open |
|---|---|---|
| API (prod) | `kubectl -n headway-prod port-forward svc/headway-api 8002:80` | http://localhost:8002/docs |
| Dashboard | `kubectl -n monitoring port-forward svc/grafana 3000:80` | http://localhost:3000/d/headway-api |
| Argo CD | `kubectl -n argocd port-forward svc/argocd-server 8081:443` | https://localhost:8081 (user `admin`) |

Delete everything with `kind delete cluster --name gitops`.

## How a change reaches production

1. A pull request runs the tests, renders the charts, scans the manifests and the image, then deploys that exact commit to a temporary cluster with Argo CD.
2. After the merge, the image that was tested is published. It is not rebuilt. CI commits its tag to `environments/dev/image.yaml`, and Argo CD deploys it.
3. The **Promote dev to prod** workflow prepares a branch that copies the dev tag to prod. Merging that pull request is the deployment.
4. To roll back, revert that commit.

CI has no access to any cluster. Argo CD pulls from Git, so there are no cluster credentials to steal from the pipeline.

## Design decisions

- **Hardened by default.** Pods run as a non-root user with a read-only filesystem and no capabilities. Namespaces enforce the `restricted` Pod Security Standard, so Kubernetes refuses anything weaker.
- **Closed network.** Only Prometheus and the API's own namespace can reach it, and it cannot call out.
- **Pinned pipeline.** Actions are pinned to a commit, not a version tag. In March 2026 the tags of `trivy-action` were [moved to code that stole credentials](https://github.com/aquasecurity/trivy/security/advisories/GHSA-69fq-xp46-6x23). Here Trivy runs as a plain container, with no secrets.
- **Rolling updates designed not to drop requests.** No pod is removed before its replacement is ready, and a stopping pod keeps serving for 5 seconds.
- **Argo CD waits for child applications.** It ignores their health by default, so a custom health check makes monitoring come up before the API.

## What CI proves on the cluster

`scripts/e2e.sh` checks that every application becomes healthy, that the API answers in dev and prod, that Argo CD undoes a manual change, that an insecure pod is refused, that another namespace is blocked, that the autoscaler reads real CPU usage, and that every alert and dashboard panel works.

## Known limits

- Argo CD restores what Git defines, but does not remove an *extra* field someone adds by hand, such as a new environment variable.
- Dev and prod are namespaces in one local cluster. A real setup would use separate clusters.
- Alerts are visible in Prometheus but not sent anywhere: Alertmanager is off to save memory.
- No ingress or TLS: access is through `kubectl port-forward`.
