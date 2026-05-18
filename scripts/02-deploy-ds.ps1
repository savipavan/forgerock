<#
.SYNOPSIS
  Deploy OpenDJ StatefulSets (ds-cts and ds-idrepo) and wait for them to be ready.

.NOTES
  OpenDJ initialises automatically on first boot when the data directory is empty.
  Subsequent restarts skip setup and start directly — data is on the PV.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$k8sRoot = "$PSScriptRoot\..\k8s"

Write-Host "==> Applying PersistentVolumes..."
kubectl apply -f "$k8sRoot\storage\ds-cts-pv.yaml"
kubectl apply -f "$k8sRoot\storage\ds-idrepo-pv.yaml"

Write-Host "==> Applying PersistentVolumeClaims..."
kubectl apply -f "$k8sRoot\storage\ds-cts-pvc.yaml"
kubectl apply -f "$k8sRoot\storage\ds-idrepo-pvc.yaml"

Write-Host "==> Deploying ds-cts (OpenDJ token store)..."
kubectl apply -f "$k8sRoot\ds\ds-cts-service.yaml"
kubectl apply -f "$k8sRoot\ds\ds-cts-statefulset.yaml"

Write-Host "==> Deploying ds-idrepo (OpenDJ identity + config store)..."
kubectl apply -f "$k8sRoot\ds\ds-idrepo-service.yaml"
kubectl apply -f "$k8sRoot\ds\ds-idrepo-statefulset.yaml"

Write-Host ""
Write-Host "==> Waiting for ds-cts to be ready (first pull of openidentityplatform/opendj may take a minute)..."
kubectl rollout status statefulset/ds-cts -n forgerock --timeout=300s

Write-Host "==> Waiting for ds-idrepo to be ready..."
kubectl rollout status statefulset/ds-idrepo -n forgerock --timeout=300s

Write-Host ""
Write-Host "==> DS pod status:"
kubectl get pods -n forgerock -l component=directory-service -o wide

Write-Host ""
Write-Host "==> Quick LDAP connectivity check..."
kubectl exec -n forgerock ds-idrepo-0 -- `
    /opt/opendj/bin/ldapsearch `
    --hostname localhost --port 1389 `
    --bindDN "cn=Directory Manager" `
    --bindPassword Passw0rd123! `
    --baseDN "" --searchScope base "(objectClass=*)" namingContexts 2>$null
Write-Host ""
Write-Host "==> OpenDJ is ready. Next step: .\scripts\03-deploy-am.ps1"
