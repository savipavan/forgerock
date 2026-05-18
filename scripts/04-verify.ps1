<#
.SYNOPSIS
  Verify the ForgeRock POC deployment — checks pod health, DS connectivity, and AM endpoints.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = "SilentlyContinue"

$AM_AUTHN_URL = "http://localhost:30080/openam"
$AM_AUTHZ_URL = "http://localhost:30081/openam"

Write-Host "=== ForgeRock POC Health Check ===" -ForegroundColor Cyan

Write-Host "`n-- Pod Status --"
kubectl get pods -n forgerock -o wide

Write-Host "`n-- PersistentVolumes --"
kubectl get pv,pvc -n forgerock

Write-Host "`n-- Services & Endpoints --"
kubectl get svc -n forgerock
kubectl get ingress -n forgerock

Write-Host "`n-- AM-authn liveness ($AM_AUTHN_URL/isAlive.jsp) --"
try {
    $r = Invoke-WebRequest -Uri "$AM_AUTHN_URL/isAlive.jsp" -UseBasicParsing -TimeoutSec 10
    if ($r.StatusCode -eq 200) {
        Write-Host "  [OK] am-authn is alive" -ForegroundColor Green
    } else {
        Write-Host "  [WARN] Unexpected status: $($r.StatusCode)" -ForegroundColor Yellow
    }
} catch {
    Write-Host "  [FAIL] am-authn not reachable: $_" -ForegroundColor Red
}

Write-Host "`n-- AM-authz liveness ($AM_AUTHZ_URL/isAlive.jsp) --"
try {
    $r = Invoke-WebRequest -Uri "$AM_AUTHZ_URL/isAlive.jsp" -UseBasicParsing -TimeoutSec 10
    if ($r.StatusCode -eq 200) {
        Write-Host "  [OK] am-authz is alive" -ForegroundColor Green
    } else {
        Write-Host "  [WARN] Unexpected status: $($r.StatusCode)" -ForegroundColor Yellow
    }
} catch {
    Write-Host "  [FAIL] am-authz not reachable: $_" -ForegroundColor Red
}

Write-Host "`n-- DS-CTS LDAP check (via kubectl exec) --"
kubectl exec -n forgerock ds-cts-0 -- `
    /opt/opendj/bin/ldapsearch `
    --hostname localhost --port 1389 `
    --bindDN "uid=admin" --bindPassword '$DS_UID_ADMIN_PASSWORD' `
    --baseDN "cn=Root DSE" --searchScope base "(objectClass=*)" 1.1 2>&1 |
    Select-Object -First 5

Write-Host "`n-- DS-idrepo LDAP check (via kubectl exec) --"
kubectl exec -n forgerock ds-idrepo-0 -- `
    /opt/opendj/bin/ldapsearch `
    --hostname localhost --port 1389 `
    --bindDN "uid=admin" --bindPassword '$DS_UID_ADMIN_PASSWORD' `
    --baseDN "cn=Root DSE" --searchScope base "(objectClass=*)" 1.1 2>&1 |
    Select-Object -First 5

Write-Host "`n-- Recent AM-authn pod logs (last 20 lines) --"
kubectl logs -n forgerock deployment/am-authn --tail=20

Write-Host "`n=== End of Health Check ===" -ForegroundColor Cyan
