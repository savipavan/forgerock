<#
.SYNOPSIS
  Deploy am-authn and am-authz (OpenAM) pods, plus nginx Ingress.

.NOTES
  Each AM pod runs a silent configurator init-container on first boot.
  This contacts ds-idrepo and writes OpenAM config — takes ~3-5 minutes.
  Subsequent restarts skip the configurator (config lives in the emptyDir volume
  which is recreated each restart — for persistence across pod restarts,
  see README.md section "Making OpenAM config persistent").
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$k8sRoot = "$PSScriptRoot\..\k8s"

Write-Host "==> Installing nginx Ingress controller (if not present)..."
$ingressNs = kubectl get ns ingress-nginx --ignore-not-found 2>$null
if (-not $ingressNs) {
    kubectl apply -f "https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.10.0/deploy/static/provider/cloud/deploy.yaml"
    Write-Host "  Waiting for ingress controller..."
    kubectl wait --namespace ingress-nginx `
        --for=condition=ready pod `
        --selector=app.kubernetes.io/component=controller `
        --timeout=120s
} else {
    Write-Host "  Already installed."
}

Write-Host "==> Deploying am-authn (OpenAM — authentication pod)..."
kubectl apply -f "$k8sRoot\am\am-authn-deployment.yaml"
kubectl apply -f "$k8sRoot\am\am-authn-service.yaml"

Write-Host "==> Deploying am-authz (OpenAM — authorization/policy pod)..."
kubectl apply -f "$k8sRoot\am\am-authz-deployment.yaml"
kubectl apply -f "$k8sRoot\am\am-authz-service.yaml"

Write-Host "==> Applying Ingress rules..."
kubectl apply -f "$k8sRoot\ingress\ingress.yaml"

Write-Host ""
Write-Host "==> Waiting for am-authn (init-container runs OpenAM configurator — may take 3-5 min)..."
kubectl rollout status deployment/am-authn -n forgerock --timeout=600s

Write-Host "==> Waiting for am-authz..."
kubectl rollout status deployment/am-authz -n forgerock --timeout=600s

Write-Host ""
Write-Host "==> All pods:"
kubectl get pods -n forgerock -o wide

Write-Host ""
Write-Host "==> Access URLs:" -ForegroundColor Green
Write-Host "  OpenAM Login UI :  http://localhost:30080/openam/XUI/"
Write-Host "  OpenAM REST auth:  http://localhost:30080/openam/json/authenticate"
Write-Host "  Policy evaluation: http://localhost:30081/openam/json/policies?_action=evaluate"
Write-Host "  OAuth2 authorize:  http://localhost:30081/openam/oauth2/authorize"
Write-Host ""
Write-Host "  Via Ingress (add to hosts file first):"
Write-Host "    http://am.localtest.me/openam/XUI/"
Write-Host "    127.0.0.1  am.localtest.me  ig.localtest.me"
Write-Host ""
Write-Host "  Admin credentials:  amadmin / Passw0rd123!  (from 01-setup.ps1)"
Write-Host ""
Write-Host "Next step: .\scripts\04-verify.ps1"
