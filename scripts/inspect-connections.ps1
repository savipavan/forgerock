<#
.SYNOPSIS
  Programmatically inspect the full ForgeRock topology:
  IG routes, AM configuration, DS status, and inter-pod connectivity.

.DESCRIPTION
  Run at any time after deployment to see what is configured and how components connect.
  Output is structured — pipe to Out-File to save a snapshot.

.EXAMPLE
  .\inspect-connections.ps1
  .\inspect-connections.ps1 | Out-File snapshot-$(Get-Date -f yyyyMMdd-HHmm).txt
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = "SilentlyContinue"

$AM_URL    = "http://localhost:30080/openam"
$AUTHZ_URL = "http://localhost:30081/openam"
$IG_URL    = "http://localhost:30082"

$AM_ADMIN  = "amadmin"
$AM_PWD    = "Passw0rd123!"   # change to match your 01-setup.ps1

function Section([string]$title) {
    Write-Host ""
    Write-Host ("=" * 60) -ForegroundColor Cyan
    Write-Host "  $title" -ForegroundColor Cyan
    Write-Host ("=" * 60) -ForegroundColor Cyan
}

function SubSection([string]$title) {
    Write-Host ""
    Write-Host "-- $title --" -ForegroundColor Yellow
}

# ═══════════════════════════════════════════════════════════════
Section "1. KUBERNETES — POD & SERVICE TOPOLOGY"
# ═══════════════════════════════════════════════════════════════

SubSection "All pods in namespace 'forgerock'"
kubectl get pods -n forgerock -o wide

SubSection "Services and exposed ports"
kubectl get svc -n forgerock

SubSection "Ingress rules (path → service routing)"
kubectl get ingress -n forgerock -o yaml |
    Select-String -Pattern "(host|path|serviceName|service:|name:|number:)" |
    ForEach-Object { $_.Line.Trim() }

SubSection "PersistentVolumes (where DS data lives on disk)"
kubectl get pv,pvc -n forgerock -o wide

SubSection "Pod-to-pod DNS names (cluster-internal)"
Write-Host @"
  ds-cts-0.ds-cts.forgerock.svc.cluster.local:1389     ← CTS token store
  ds-idrepo-0.ds-idrepo.forgerock.svc.cluster.local:1389 ← Identity + config store
  am-authn.forgerock.svc.cluster.local:80              ← Authentication pod
  am-authz.forgerock.svc.cluster.local:80              ← Authorization/policy pod
  ig.forgerock.svc.cluster.local:80                    ← Identity Gateway
  httpbin.forgerock.svc.cluster.local:80               ← Test backend
"@

# ═══════════════════════════════════════════════════════════════
Section "2. IG — ROUTES AND CONNECTIONS"
# ═══════════════════════════════════════════════════════════════

SubSection "IG server info"
try {
    $igInfo = Invoke-RestMethod "$IG_URL/openig/api/info" -TimeoutSec 5
    $igInfo | ConvertTo-Json -Depth 3
} catch { Write-Host "  [UNREACHABLE] IG not responding at $IG_URL" -ForegroundColor Red }

SubSection "IG loaded routes (each route = one traffic pattern)"
try {
    $routes = Invoke-RestMethod "$IG_URL/openig/api/system/objects/router-handler/routes" -TimeoutSec 5
    $routes.result | ForEach-Object {
        Write-Host "  Route: $($_.id)" -ForegroundColor Green
        Write-Host "    Condition : $($_.condition)"
        Write-Host "    Handler   : $($_.handler.type)"
    }
} catch { Write-Host "  [UNREACHABLE] Cannot list routes" -ForegroundColor Red }

SubSection "IG route detail — OAuth2 Resource Server (route 01)"
try {
    Invoke-RestMethod "$IG_URL/openig/api/system/objects/router-handler/routes/01-oauth2-resource-server" -TimeoutSec 5 |
        ConvertTo-Json -Depth 5
} catch { Write-Host "  Route 01 not loaded or IG unreachable" }

SubSection "IG ENV vars as seen from the pod (connection targets)"
kubectl exec -n forgerock deployment/ig -- env 2>$null |
    Where-Object { $_ -match "^(AM_URI|AM_AUTHN_URI|BACKEND_URI|IG_AGENT_ID|IG_CLIENT_ID|OPENIG)" } |
    Sort-Object

SubSection "Test IG → AM-authz connectivity (from inside IG pod)"
kubectl exec -n forgerock deployment/ig -- `
    wget -qO- "http://am-authz/openam/isAlive.jsp" 2>$null
Write-Host ""

# ═══════════════════════════════════════════════════════════════
Section "3. AM — CONFIGURATION AND AGENTS"
# ═══════════════════════════════════════════════════════════════

SubSection "Authenticate to AM and get SSO token"
try {
    $authHeaders = @{
        "Content-Type"       = "application/json"
        "Accept-API-Version" = "resource=2.0, protocol=1.0"
        "X-OpenAM-Username"  = $AM_ADMIN
        "X-OpenAM-Password"  = $AM_PWD
    }
    $authResp = Invoke-RestMethod -Method POST `
        -Uri "$AM_URL/json/authenticate" `
        -Headers $authHeaders -TimeoutSec 10
    $script:token = $authResp.tokenId
    Write-Host "  [OK] Got SSO token: $($script:token.Substring(0,20))..."
} catch {
    Write-Host "  [FAIL] Could not authenticate: $_" -ForegroundColor Red
    $script:token = $null
}

if ($script:token) {
    $ssoH = @{
        "iPlanetDirectoryPro" = $script:token
        "Accept-API-Version"  = "resource=1.0"
        "Content-Type"        = "application/json"
    }

    SubSection "Registered Identity Gateway agents"
    try {
        $agents = Invoke-RestMethod `
            -Uri "$AM_URL/json/realms/root/realm-config/agents/IdentityGatewayAgent?_queryFilter=true" `
            -Headers $ssoH -TimeoutSec 10
        $agents.result | ForEach-Object {
            Write-Host "  Agent ID    : $($_._id)"
            Write-Host "  Root URL    : $($_.'com.sun.identity.agents.config.agentrooturl')"
            Write-Host ""
        }
    } catch { Write-Host "  Could not list IG agents" }

    SubSection "Registered OAuth2 clients (used by IG for introspection)"
    try {
        $clients = Invoke-RestMethod `
            -Uri "$AM_URL/json/realms/root/realm-config/agents/OAuth2Client?_queryFilter=true" `
            -Headers $ssoH -TimeoutSec 10
        $clients.result | ForEach-Object {
            Write-Host "  Client ID   : $($_._id)"
            Write-Host "  Grant types : $($_.'com.forgerock.openam.oauth2.client.grant.types' -join ', ')"
            Write-Host "  Scopes      : $($_.'com.forgerock.openam.oauth2.client.scopes' -join ', ')"
            Write-Host ""
        }
    } catch { Write-Host "  Could not list OAuth2 clients" }

    SubSection "AM server info (version, realm, cookie name)"
    try {
        $info = Invoke-RestMethod "$AM_URL/json/serverinfo/*" -TimeoutSec 10
        Write-Host "  AM version  : $($info.productVersion)"
        Write-Host "  Cookie name : $($info.cookieName)"
        Write-Host "  Realm       : $($info.realm)"
    } catch { Write-Host "  Could not get server info" }

    SubSection "DS stores configured in AM"
    try {
        $ds = Invoke-RestMethod `
            -Uri "$AM_URL/json/realms/root/realm-config/services/DataStoreService?_queryFilter=true" `
            -Headers $ssoH -TimeoutSec 10
        $ds | ConvertTo-Json -Depth 4
    } catch { Write-Host "  Could not query data store config" }

    SubSection "AM-authz: policy evaluation test (expects 403 without valid session)"
    try {
        $evalBody = @{
            resources    = @("http://ig.localtest.me/api/policy-protected")
            application  = "iPlanetAMWebAgentService"
            subject      = @{ ssoToken = "invalid-token" }
        } | ConvertTo-Json
        $policyResp = Invoke-RestMethod -Method POST `
            -Uri "$AUTHZ_URL/json/realms/root/policies?_action=evaluate" `
            -Headers $ssoH -Body $evalBody -TimeoutSec 10
        Write-Host "  Policy eval response:"
        $policyResp | ConvertTo-Json -Depth 4
    } catch { Write-Host "  Policy eval failed (expected if no policies configured yet)" }
}

# ═══════════════════════════════════════════════════════════════
Section "4. DS — DIRECTORY SERVICE STATUS"
# ═══════════════════════════════════════════════════════════════

SubSection "DS-CTS: LDAP Root DSE (confirms DS is running and accessible)"
kubectl exec -n forgerock ds-cts-0 -- `
    /opt/opendj/bin/ldapsearch `
    --hostname localhost --port 1389 `
    --bindDN "uid=admin" --bindPasswordFile /dev/stdin `
    --baseDN "" --searchScope base "(objectClass=*)" `
    supportedLDAPVersion vendorName vendorVersion 2>$null

SubSection "DS-CTS: token count in CTS store"
kubectl exec -n forgerock ds-cts-0 -- `
    /opt/opendj/bin/ldapsearch `
    --hostname localhost --port 1389 `
    --bindDN "uid=admin" --bindPasswordFile /dev/stdin `
    --baseDN "ou=tokens,dc=openam,dc=forgerock,dc=org" `
    --searchScope one "(objectClass=*)" dn 2>$null |
    Measure-Object -Line

SubSection "DS-idrepo: user count in identity store"
kubectl exec -n forgerock ds-idrepo-0 -- `
    /opt/opendj/bin/ldapsearch `
    --hostname localhost --port 1389 `
    --bindDN "uid=admin" --bindPasswordFile /dev/stdin `
    --baseDN "ou=people,dc=openam,dc=forgerock,dc=org" `
    --searchScope one "(objectClass=inetOrgPerson)" uid 2>$null |
    Measure-Object -Line

SubSection "DS-CTS replication status"
kubectl exec -n forgerock ds-cts-0 -- `
    /opt/opendj/bin/dsreplication status `
    --hostname ds-cts-0.ds-cts --port 4444 `
    --bindDN "uid=admin" --bindPasswordFile /dev/stdin `
    --trustAll 2>$null

# ═══════════════════════════════════════════════════════════════
Section "5. END-TO-END CONNECTION MAP"
# ═══════════════════════════════════════════════════════════════
Write-Host @"

  Client (browser / curl)
      │
      ▼  :30082 (NodePort) or ig.localtest.me (Ingress)
  ┌───────────────────────────────────────────────────┐
  │  IG pod                                           │
  │   Route 01 /api/protected                        │
  │     → OAuth2ResourceServerFilter                 │
  │        → POST am-authz:80/openam/oauth2/introspect│ ──► am-authz pod
  │   Route 02 /api/policy-protected                 │
  │     → PolicyEnforcementFilter                    │
  │        → POST am-authz:80/openam/json/policies.. │ ──► am-authz pod
  │   Route 03 /app                                  │
  │     → SingleSignOnFilter                         │
  │        → GET  am-authn:80/openam/json/sessions/..│ ──► am-authn pod
  │   All routes → ReverseProxyHandler               │
  │        → http://httpbin:80                       │ ──► httpbin pod
  └───────────────────────────────────────────────────┘

  am-authn pod ──LDAP:1389──► ds-idrepo-0 (identity + config store)
  am-authn pod ──LDAP:1389──► ds-cts-0    (token/session store)
  am-authz pod ──LDAP:1389──► ds-idrepo-0
  am-authz pod ──LDAP:1389──► ds-cts-0

  Local drive:
    C:\Users\varri\forgerock\data\ds-cts\    ← CTS pod PersistentVolume
    C:\Users\varri\forgerock\data\ds-idrepo\ ← idrepo pod PersistentVolume

"@

Write-Host "=== Inspection complete ===" -ForegroundColor Cyan
