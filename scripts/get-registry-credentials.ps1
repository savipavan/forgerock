<#
.SYNOPSIS
  Explains all ways to obtain gcr.io/forgerock-io registry credentials
  and validates that your gcp-key.json is working.

.DESCRIPTION
  ForgeRock container images are hosted on Google Container Registry (GCR).
  Access requires a GCP service account key from ForgeRock Backstage.
  This script covers three methods and then validates the key you have.
#>

Write-Host @"

╔══════════════════════════════════════════════════════════════╗
║   How to get gcr.io/forgerock-io credentials                ║
╚══════════════════════════════════════════════════════════════╝

─── METHOD 1 (RECOMMENDED): ForgeRock Backstage ────────────────
  This is the official way for ForgeRock customers and partners.

  1. Open: https://backstage.forgerock.com
  2. Sign in with your ForgeRock account (same as support portal)
  3. Top menu → Downloads → DevOps
  4. Scroll to section: "Automated Access / CI-CD Credentials"
  5. Click: "Generate New Key" or "Download Service Account Key"
  6. A file named something like 'forgerock-downloads-xxxxx.json' downloads
  7. Rename it:   gcp-key.json
  8. Move it to:  $PSScriptRoot\..\gcp-key.json

  NOTE: The key gives pull-only access to gcr.io/forgerock-io/*
  It does NOT expire but can be revoked from Backstage.

─── METHOD 2: ForgeRock Support / CSM ──────────────────────────
  If your Backstage account doesn't show "DevOps" section:
  - Open a ticket at: https://backstage.forgerock.com/support
  - Request: "Service account JSON key for gcr.io/forgerock-io"
  - They typically respond within 1 business day

─── METHOD 3: forgeops Public Images (no key needed) ───────────
  ForgeRock also publishes some images to a PUBLIC registry
  with no authentication required:

    us-docker.pkg.dev/forgeops-public/images/am:7.4.0
    us-docker.pkg.dev/forgeops-public/images/ds:7.4.0
    us-docker.pkg.dev/forgeops-public/images/ig:7.4.0
    us-docker.pkg.dev/forgeops-public/images/idm:7.4.0

  To use these, edit your YAML files to change 'image:' lines:
    gcr.io/forgerock-io/am:7.4.0
    → us-docker.pkg.dev/forgeops-public/images/am:7.4.0

  Then skip the imagePullSecret setup — no gcp-key.json needed.
  These are the same images, just on a different registry.

  Pull test (no auth):
    docker pull us-docker.pkg.dev/forgeops-public/images/am:7.4.0

"@ -ForegroundColor White

# ─── Validate the key you already have ───────────────────────────────────────
$keyPath = "$PSScriptRoot\..\gcp-key.json"

Write-Host "─── Validating gcp-key.json ────────────────────────────────────" -ForegroundColor Cyan

if (-not (Test-Path $keyPath)) {
    Write-Host "[MISSING] gcp-key.json not found at: $keyPath" -ForegroundColor Red
    Write-Host "          Follow Method 1 or 2 above, then re-run this script." -ForegroundColor Yellow
    exit 1
}

# Check it parses as JSON and has required fields
try {
    $key = Get-Content $keyPath -Raw | ConvertFrom-Json
} catch {
    Write-Host "[INVALID] gcp-key.json is not valid JSON: $_" -ForegroundColor Red
    exit 1
}

$required = @("type","project_id","private_key_id","private_key","client_email")
$missing  = $required | Where-Object { -not $key.$_ }
if ($missing) {
    Write-Host "[INVALID] gcp-key.json is missing fields: $($missing -join ', ')" -ForegroundColor Red
    Write-Host "          Make sure you downloaded the full service account JSON, not a partial file." -ForegroundColor Yellow
    exit 1
}

if ($key._INSTRUCTIONS) {
    Write-Host "[SAMPLE]  This is gcp-key.json.sample, not a real key." -ForegroundColor Yellow
    Write-Host "          Replace it with your real key from Backstage." -ForegroundColor Yellow
    exit 1
}

Write-Host "[OK] gcp-key.json is valid JSON with required fields." -ForegroundColor Green
Write-Host "     project_id   : $($key.project_id)"
Write-Host "     client_email : $($key.client_email)"

# Try a docker pull to confirm the key actually works
Write-Host ""
Write-Host "─── Testing pull access (requires Docker running) ──────────────" -ForegroundColor Cyan

$dockerAvailable = Get-Command docker -ErrorAction SilentlyContinue
if (-not $dockerAvailable) {
    Write-Host "[SKIP] Docker not found in PATH — cannot test pull." -ForegroundColor Yellow
} else {
    Write-Host "Authenticating to gcr.io..."
    $keyContent = Get-Content $keyPath -Raw
    $loginResult = $keyContent | docker login -u _json_key --password-stdin gcr.io 2>&1
    if ($LASTEXITCODE -eq 0) {
        Write-Host "[OK] docker login to gcr.io succeeded." -ForegroundColor Green

        Write-Host "Checking image manifest (no download — fast)..."
        $manifest = docker manifest inspect gcr.io/forgerock-io/am:7.4.0 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-Host "[OK] gcr.io/forgerock-io/am:7.4.0 is accessible." -ForegroundColor Green
        } else {
            Write-Host "[WARN] Image not found or tag differs. Check your exact image tags in Backstage." -ForegroundColor Yellow
            Write-Host "       Try: docker manifest inspect gcr.io/forgerock-io/am:7.x.x" -ForegroundColor Yellow
        }
    } else {
        Write-Host "[FAIL] docker login failed:" -ForegroundColor Red
        Write-Host $loginResult -ForegroundColor Red
        Write-Host "       Verify the key has not been revoked in Backstage." -ForegroundColor Yellow
    }
}

# ─── Create the k8s imagePullSecret from this key ─────────────────────────────
Write-Host ""
Write-Host "─── Create k8s imagePullSecret from this key ───────────────────" -ForegroundColor Cyan
Write-Host "Run this to create/update the pull secret in your cluster:"
Write-Host ""
Write-Host '  $key = Get-Content gcp-key.json -Raw' -ForegroundColor DarkGray
Write-Host '  kubectl create secret docker-registry forgerock-registry \' -ForegroundColor DarkGray
Write-Host '    --docker-server=gcr.io \' -ForegroundColor DarkGray
Write-Host '    --docker-username=_json_key \' -ForegroundColor DarkGray
Write-Host '    "--docker-password=$key" \' -ForegroundColor DarkGray
Write-Host '    -n forgerock --dry-run=client -o yaml | kubectl apply -f -' -ForegroundColor DarkGray
Write-Host ""
Write-Host "Or just run: .\scripts\01-setup.ps1  (does this automatically)"
