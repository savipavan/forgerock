<#
.SYNOPSIS
  Tear down all ForgeRock POC resources from the cluster.
  DATA on the local drive is preserved (remove C:\Users\varri\forgerock\data\ manually to wipe DS state).

.PARAMETER IncludeData
  Also delete the local data directories (irreversible).
#>

param([switch]$IncludeData)

Set-StrictMode -Version Latest
$ErrorActionPreference = "SilentlyContinue"

Write-Host "==> Deleting AM deployments and services..."
kubectl delete deployment am-authn am-authz -n forgerock
kubectl delete service am-authn am-authn-nodeport am-authz am-authz-nodeport -n forgerock
kubectl delete ingress forgerock-ingress -n forgerock

Write-Host "==> Deleting DS StatefulSets and services..."
kubectl delete statefulset ds-cts ds-idrepo -n forgerock
kubectl delete service ds-cts ds-idrepo -n forgerock

Write-Host "==> Deleting secrets..."
kubectl delete secret am-secrets ds-passwords forgerock-registry -n forgerock

Write-Host "==> Deleting PVCs..."
kubectl delete pvc ds-cts-data ds-idrepo-data -n forgerock

Write-Host "==> Deleting PVs..."
kubectl delete pv ds-cts-pv ds-idrepo-pv

Write-Host "==> Deleting namespace..."
kubectl delete namespace forgerock

if ($IncludeData) {
    Write-Host "==> Removing local data directories..." -ForegroundColor Yellow
    Remove-Item -Recurse -Force "C:\Users\varri\forgerock\data" -Confirm:$false
    Write-Host "  Data directories removed."
} else {
    Write-Host ""
    Write-Host "  Local data preserved at C:\Users\varri\forgerock\data\"
    Write-Host "  Run with -IncludeData to also delete DS data."
}

Write-Host ""
Write-Host "==> Cleanup complete."
