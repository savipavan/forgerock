<#
.SYNOPSIS
  Register an IG agent + OAuth2 client in AM, then deploy the IG pod.

.NOTES
  Prerequisites: AM (am-authn + am-authz) must be running.
  Run after 03-deploy-am.ps1.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ─── Config — edit these ──────────────────────────────────────────────────────
$AM_URL        = "http://localhost:30080/openam"  # am-authn NodePort
$AM_ADMIN_USER = "amadmin"
$AM_ADMIN_PWD  = "Passw0rd123!"                   # must match 01-setup.ps1

$IG_AGENT_ID   = "ig-agent"
$IG_AGENT_PWD  = "IgAgent123!"

$IG_CLIENT_ID     = "ig-client"
$IG_CLIENT_SECRET = "IgClientSecret123!"
# ─────────────────────────────────────────────────────────────────────────────

$k8sRoot = "$PSScriptRoot\..\k8s"
$headers = @{ "Content-Type" = "application/json"; "Accept-API-Version" = "resource=2.0, protocol=1.0" }

Write-Host "==> Authenticating to AM as amadmin..."
$authBody = @{ username = $AM_ADMIN_USER; password = $AM_ADMIN_PWD } | ConvertTo-Json
$authResp = Invoke-RestMethod -Method POST `
    -Uri "$AM_URL/json/authenticate?authIndexType=service&authIndexValue=ldapService" `
    -Headers $headers -Body $authBody
$token = $authResp.tokenId
if (-not $token) { Write-Error "AM authentication failed. Is am-authn running?" }
Write-Host "  Got SSO token."

$ssoHeaders = $headers + @{ "iPlanetDirectoryPro" = $token }

# ── Step 1: Register IG agent in AM ──────────────────────────────────────────
Write-Host "==> Registering Identity Gateway agent '$IG_AGENT_ID' in AM..."
$agentBody = @{
    "com.sun.identity.agents.config.login.url"           = @("$AM_URL/XUI/#login")
    "userpassword"                                       = $IG_AGENT_PWD
    "AgentType"                                          = "IdentityGatewayAgent"
    "com.sun.identity.agents.config.agentrooturl"        = @("http://ig.localtest.me/")
    "com.forgerock.agents.config.payload.encryption.key" = ""
} | ConvertTo-Json

try {
    Invoke-RestMethod -Method PUT `
        -Uri "$AM_URL/json/realms/root/realm-config/agents/IdentityGatewayAgent/$IG_AGENT_ID" `
        -Headers $ssoHeaders -Body $agentBody | Out-Null
    Write-Host "  IG agent registered."
} catch {
    if ($_.Exception.Response.StatusCode -eq 409) {
        Write-Host "  IG agent already exists, skipping."
    } else {
        Write-Warning "  IG agent registration failed: $_"
    }
}

# ── Step 2: Register OAuth2 client for token introspection ────────────────────
Write-Host "==> Registering OAuth2 client '$IG_CLIENT_ID' in AM..."
$clientBody = @{
    "clientType"                      = "Confidential"
    "userpassword"                    = $IG_CLIENT_SECRET
    "com.forgerock.openam.oauth2.client.grant.types" = @("client_credentials", "authorization_code")
    "com.forgerock.openam.oauth2.client.scopes"      = @("openid|OpenID Connect", "profile|Profile")
    "tokenIntrospection"              = "ALLOW_ALL"
    "agentgroup"                      = ""
} | ConvertTo-Json

try {
    Invoke-RestMethod -Method PUT `
        -Uri "$AM_URL/json/realms/root/realm-config/agents/OAuth2Client/$IG_CLIENT_ID" `
        -Headers $ssoHeaders -Body $clientBody | Out-Null
    Write-Host "  OAuth2 client registered."
} catch {
    if ($_.Exception.Response.StatusCode -eq 409) {
        Write-Host "  OAuth2 client already exists, skipping."
    } else {
        Write-Warning "  OAuth2 client registration failed: $_"
    }
}

# ── Step 3: Create k8s secret for IG ─────────────────────────────────────────
Write-Host "==> Creating ig-secrets in k8s..."
kubectl create secret generic ig-secrets `
    "--from-literal=IG_AGENT_ID=$IG_AGENT_ID" `
    "--from-literal=IG_AGENT_PASSWORD=$IG_AGENT_PWD" `
    "--from-literal=IG_CLIENT_ID=$IG_CLIENT_ID" `
    "--from-literal=IG_CLIENT_SECRET=$IG_CLIENT_SECRET" `
    -n forgerock `
    --dry-run=client -o yaml | kubectl apply -f -

# ── Step 4: Deploy test backend and IG ───────────────────────────────────────
Write-Host "==> Deploying httpbin test backend..."
kubectl apply -f "$k8sRoot\ig\httpbin-backend.yaml"

Write-Host "==> Applying IG ConfigMap..."
kubectl apply -f "$k8sRoot\ig\ig-configmap.yaml"

Write-Host "==> Deploying IG..."
kubectl apply -f "$k8sRoot\ig\ig-deployment.yaml"
kubectl apply -f "$k8sRoot\ig\ig-service.yaml"

Write-Host "==> Updating Ingress to include IG route..."
kubectl apply -f "$k8sRoot\ingress\ingress.yaml"

Write-Host "==> Waiting for IG rollout..."
kubectl rollout status deployment/ig -n forgerock --timeout=120s

Write-Host ""
Write-Host "==> All pods:"
kubectl get pods -n forgerock -o wide

Write-Host ""
Write-Host "==> IG Access URLs:"
Write-Host "  IG admin info:          http://localhost:30082/openig/api/info"
Write-Host "  IG routes list:         http://localhost:30082/openig/api/system/objects/router-handler/routes"
Write-Host "  OAuth2-protected path:  http://localhost:30082/api/protected  (needs Bearer token)"
Write-Host "  Policy-protected path:  http://localhost:30082/api/policy-protected"
Write-Host "  SSO-protected path:     http://localhost:30082/app"
Write-Host ""
Write-Host "  Add to hosts file:"
Write-Host "    127.0.0.1  ig.localtest.me"
Write-Host ""
Write-Host "Next step: .\scripts\inspect-connections.ps1"
