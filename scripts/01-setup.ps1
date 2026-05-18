<#
.SYNOPSIS
  Bootstrap: creates local data directories, namespace, and k8s secrets.
  Uses Open Identity Platform (open-source) images from public Docker Hub — no registry login needed.

.NOTES
  Run once before deploying. Re-running is safe (idempotent).
  Prerequisites:
    - Docker Desktop running with Kubernetes enabled
    - kubectl context set to docker-desktop
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ─── Config — edit these values ───────────────────────────────────────────────
$DS_ADMIN_PWD   = "Passw0rd123!"    # OpenDJ directory manager password (min 8 chars)
$DS_MONITOR_PWD = "Monitor123!"     # OpenDJ monitor user password
$AM_ADMIN_PWD   = "Passw0rd123!"    # OpenAM amadmin password
# 32-char random string for AM cookie encryption — auto-generated, save the output
$AM_ENC_KEY     = -join ((65..90) + (97..122) + (48..57) | Get-Random -Count 32 | ForEach-Object {[char]$_})
# ──────────────────────────────────────────────────────────────────────────────

Write-Host @"

  Open Identity Platform OSS Stack
  ─────────────────────────────────
  OpenDJ  → openidentityplatform/opendj:latest    (no auth)
  OpenAM  → openidentityplatform/openam:latest    (no auth)
  OpenIG  → openidentityplatform/openig:latest    (no auth)

  All images are public Docker Hub — no GCR key or Backstage account needed.

"@ -ForegroundColor Cyan

Write-Host "==> Verifying kubectl context..."
$ctx = kubectl config current-context 2>$null
if ($ctx -ne "docker-desktop") {
    Write-Warning "Current context is '$ctx' (expected 'docker-desktop')."
    $ans = Read-Host "Continue anyway? (y/N)"
    if ($ans -ne "y") { exit 1 }
}
Write-Host "  Context: $ctx"

Write-Host "==> Creating local data directories..."
$dataPaths = @(
    "C:\Users\varri\forgerock\data\ds-cts",
    "C:\Users\varri\forgerock\data\ds-idrepo"
)
foreach ($path in $dataPaths) {
    if (-not (Test-Path $path)) {
        New-Item -ItemType Directory -Force -Path $path | Out-Null
        Write-Host "  Created: $path"
    } else {
        Write-Host "  Exists:  $path"
    }
}

Write-Host "==> Applying StorageClass..."
kubectl apply -f "$PSScriptRoot\..\k8s\storage\storageclass.yaml"

Write-Host "==> Creating namespace..."
kubectl apply -f "$PSScriptRoot\..\k8s\namespace.yaml"

Write-Host "==> Creating DS (OpenDJ) secrets..."
kubectl create secret generic ds-passwords `
    "--from-literal=DS_UID_ADMIN_PASSWORD=$DS_ADMIN_PWD" `
    "--from-literal=DS_UID_MONITOR_PASSWORD=$DS_MONITOR_PWD" `
    -n forgerock `
    --dry-run=client -o yaml | kubectl apply -f -

Write-Host "==> Creating AM (OpenAM) secrets..."
kubectl create secret generic am-secrets `
    "--from-literal=AM_ADMIN_PWD=$AM_ADMIN_PWD" `
    "--from-literal=AM_ENCRYPTION_KEY=$AM_ENC_KEY" `
    "--from-literal=DS_ADMIN_PWD=$DS_ADMIN_PWD" `
    -n forgerock `
    --dry-run=client -o yaml | kubectl apply -f -

Write-Host "==> Applying OpenAM silent-install ConfigMap..."
kubectl apply -f "$PSScriptRoot\..\k8s\am\openam-setup-configmap.yaml"

Write-Host ""
Write-Host "==> Setup complete." -ForegroundColor Green
Write-Host "    AM_ENCRYPTION_KEY = $AM_ENC_KEY  (save this if you need to restore state)"
Write-Host ""
Write-Host "Next step: .\scripts\02-deploy-ds.ps1"
