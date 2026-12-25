# Create a local cluster, install Argo CD, and hand everything else over to Git.
# Usage: .\scripts\bootstrap.ps1 [-Revision main] [-Archive image.tar]
param([string]$Revision = "main", [string]$Archive = "")
$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")

# PowerShell does not stop by itself when a program such as kubectl fails
function Invoke-Checked([scriptblock]$Command) {
    & $Command
    if ($LASTEXITCODE -ne 0) { throw "Failed: $Command" }
}

$clusters = @(kind get clusters)
if ($clusters -notcontains "gitops") { Invoke-Checked { kind create cluster --config scripts/kind.yaml } }
Invoke-Checked { kubectl config use-context kind-gitops }
if ($Archive) { Invoke-Checked { kind load image-archive $Archive --name gitops } }

Invoke-Checked { kubectl apply --server-side --force-conflicts -k argocd/install }
foreach ($d in "argocd-repo-server", "argocd-server", "argocd-redis", "argocd-applicationset-controller") {
    Invoke-Checked { kubectl -n argocd rollout status "deployment/$d" --timeout=300s }
}
Invoke-Checked { kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=300s }

$root = (Get-Content argocd/root.yaml -Raw).
    Replace("targetRevision: main", "targetRevision: `"$Revision`"").
    Replace("value: main", "value: `"$Revision`"")
Invoke-Checked { $root | kubectl apply -f - }
Write-Host "Argo CD now deploys revision $Revision. Follow it with: kubectl -n argocd get applications -w"
