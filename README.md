# ForgeRock / Open Identity Platform — Local Docker Desktop POC

Uses **Open Identity Platform** open-source images — no Backstage account or GCR key needed.

| Image | Source | Replaces |
|-------|--------|---------|
| `openidentityplatform/opendj` | Docker Hub (public) | ForgeRock DS |
| `openidentityplatform/openam` | Docker Hub (public) | ForgeRock AM |
| `openidentityplatform/openig` | Docker Hub (public) | ForgeRock IG |

| Pod | Role | External Port |
|-----|------|--------------|
| `ds-cts-0` | OpenDJ — token/session store | — |
| `ds-idrepo-0` | OpenDJ — identity + config store | — |
| `am-authn` | OpenAM — authentication flows & UI | 30080 |
| `am-authz` | OpenAM — policy evaluation & OAuth2 | 30081 |
| `ig` | OpenIG — identity gateway / reverse proxy | 30082 |

**DS data** persists to `C:\Users\varri\forgerock\data\` on your Windows drive.
**OpenAM config** lives in an `emptyDir` (survives init-container restarts, not pod deletions).
See "Making OpenAM config persistent" below to promote it to a PVC.

---

## Architecture

```
                        ┌──────────────────────────────────────┐
                        │         Namespace: forgerock          │
                        │                                       │
localhost:30080 ────────▶  am-authn  ──┐                       │
                        │  (authn pod) │                        │
                        │              ├──▶ ds-idrepo:1389      │
localhost:30081 ────────▶  am-authz  ──┤   (identity + config) │
                        │  (authz pod) │                        │
                        │              └──▶ ds-cts:1389         │
am.localtest.me ──Ingress─▶ (path-based routing)  (token store)│
  /openam/XUI/* ──────────▶ am-authn               │           │
  /openam/oauth2/* ────────▶ am-authz              │           │
  /openam/json/policies/evaluate ──────────────────▶ am-authz  │
                        │                                       │
                        │  PVs → C:\...\data\ds-cts             │
                        │        C:\...\data\ds-idrepo          │
                        └──────────────────────────────────────┘
```

**Ingress routing logic:**
- `/openam/XUI/*`, `/openam/json/authenticate` → `am-authn` (login/logout/MFA flows)
- `/openam/json/policies/evaluate`, `/openam/oauth2/*` → `am-authz` (policy decisions, token issuance)

---

## Prerequisites

1. **Docker Desktop** with Kubernetes enabled (Settings → Kubernetes → Enable)
2. **kubectl** — `kubectl version` should show `docker-desktop` context
3. **ForgeRock Backstage** — service account JSON key with pull access to `gcr.io/forgerock-io`
4. **ForgeRock image tags** — verify the exact `7.4.0` tag exists in your Backstage registry; update image fields in `k8s/ds/*.yaml` and `k8s/am/*.yaml` if different

---

## Deployment Steps

No registry account or login needed — all images are public Docker Hub.

### Step 1 — Edit passwords (optional)

In `scripts/01-setup.ps1`, change default passwords if needed:
```powershell
$DS_ADMIN_PWD = "Passw0rd123!"
$AM_ADMIN_PWD = "Passw0rd123!"
```

### Step 2 — Bootstrap

```powershell
.\scripts\01-setup.ps1
```

Creates namespace, k8s secrets, local data directories, and the OpenAM silent-install ConfigMap.

### Step 3 — Deploy OpenDJ

```powershell
.\scripts\02-deploy-ds.ps1
```

Pulls `openidentityplatform/opendj`, initialises both stores. Ready in ~1 minute.

### Step 4 — Deploy OpenAM

```powershell
.\scripts\03-deploy-am.ps1
```

Pulls `openidentityplatform/openam`, runs silent configurator init-container. Takes 3-5 minutes on first boot.

### Step 5 — Deploy OpenIG (optional)

```powershell
.\scripts\05-deploy-ig.ps1
```

### Step 6 — Verify

```powershell
.\scripts\04-verify.ps1
```

### Step 5 (required) — Add OpenAM hostname to Windows hosts file

OpenAM validates that every incoming request arrives on its configured hostname (`openam`). Accessing via `localhost` returns HTTP 400 `FQDN "localhost" is not valid.`

Open **PowerShell as Administrator** and run once:

```powershell
Add-Content "$env:SystemRoot\System32\drivers\etc\hosts" "127.0.0.1  openam"
```

Then browse to **`http://openam:30080/openam/XUI`** and log in with `amadmin`.

> **Why this is needed:** OpenAM is configured with `SERVER_URL=http://openam:8080`. It only accepts requests whose `Host` header matches `openam`. Docker Desktop's NodePort exposes it on `localhost:30080`, which does not match. Adding the hosts entry makes `openam` resolve to `127.0.0.1` so the browser sends the correct `Host` header.

### Optional — Hosts file for Ingress

```
# C:\Windows\System32\drivers\etc\hosts  (append to the openam line above)
127.0.0.1  openam  am.localtest.me  ig.localtest.me
```

---

## Making OpenAM Config Persistent

By default OpenAM writes its configuration to an `emptyDir` volume which is lost when the pod is **deleted** (but survives restarts within the same pod). To persist it across pod deletions, add a PVC:

1. Create `k8s/storage/am-config-pv.yaml` (copy `ds-cts-pv.yaml`, change name/path/size to 2Gi)
2. In `am-authn-deployment.yaml`, replace `emptyDir: {}` under `volumes.openam-config` with:
   ```yaml
   persistentVolumeClaim:
     claimName: am-authn-config
   ```
3. Apply and the configurator init-container will detect the `.configured` marker and skip re-setup.

---

## Endpoints

| Endpoint | Pod | Description |
|----------|-----|-------------|
| `http://localhost:30080/openam/XUI/` | am-authn | Login UI (amadmin / Passw0rd123!) |
| `http://localhost:30080/openam/json/authenticate` | am-authn | REST authn |
| `http://localhost:30081/openam/json/policies?_action=evaluate` | am-authz | Policy eval |
| `http://localhost:30081/openam/oauth2/authorize` | am-authz | OAuth2 |
| `http://localhost:30082/openig/api/info` | ig | IG admin info |
| `http://localhost:30082/api/protected` | ig→am-authz | OAuth2 resource server test |

---

## DS Stores

| Store | Pod | Bind DN | Purpose |
|-------|-----|---------|---------|
| Identity store | `ds-idrepo` | `cn=Directory Manager` | User identities, groups |
| Config store | `ds-idrepo` | `cn=Directory Manager` | AM configuration (shared suffix) |
| Token/CTS store | `ds-cts` | `cn=Directory Manager` | Sessions, OAuth2 tokens |

> **OpenDJ vs ForgeRock DS:** OpenDJ uses `cn=Directory Manager` as the admin DN. ForgeRock DS 7.x uses `uid=admin`. All scripts and YAML use `cn=Directory Manager`.

---

## Cleanup

```powershell
.\scripts\cleanup.ps1              # Remove k8s resources, keep DS data
.\scripts\cleanup.ps1 -IncludeData # Remove everything including DS data
```

---

## Troubleshooting

**OpenDJ pod not ready — check startup logs**
```powershell
kubectl logs -n forgerock ds-cts-0
kubectl logs -n forgerock ds-idrepo-0
```
OpenDJ initialises automatically; logs will show `The Directory Server has started successfully`.

**OpenDJ PV not binding — wrong hostPath format**
```powershell
# Confirm which path Docker Desktop exposes to k8s:
kubectl run pathtest --image=busybox --restart=Never -n forgerock -- ls /run/desktop/mnt/host/c/Users/varri/forgerock/data
kubectl logs -n forgerock pathtest
kubectl delete pod pathtest -n forgerock
```
WSL2 backend: `/run/desktop/mnt/host/c/...` — Hyper-V backend: `/host_mnt/c/...`  
Edit `k8s/storage/ds-*-pv.yaml` `hostPath.path` to match.

**AM pod stuck on `Init:0/2` (wait-for-ds)**
```powershell
kubectl logs -n forgerock deployment/am-authn -c wait-for-ds
```
OpenDJ must be fully ready (check `ds-idrepo-0` is Running and readiness probe passes).

**AM pod stuck on `Init:1/2` (openam-configurator)**
```powershell
kubectl logs -n forgerock deployment/am-authn -c openam-configurator
```
The configurator runs the silent install — takes 2-3 minutes. Common failures:
- `Connection refused` to ds-idrepo: DS not ready yet (wait longer)
- `configurator-tool*.jar not found`: image path changed — check jar path inside the container:
  `kubectl exec -n forgerock deployment/am-authn -c openam-configurator -- find / -name "openam-configurator-tool*.jar" 2>/dev/null`

**AM pod `CrashLoopBackOff` after configurator succeeds**
```powershell
kubectl logs -n forgerock deployment/am-authn --previous
```
Check `am-secrets` and `ds-passwords` secrets exist: `kubectl get secret -n forgerock`

**OpenAM re-runs configuration every pod restart**
This is expected with `emptyDir` — the `.configured` marker is lost. See "Making OpenAM Config Persistent" above to fix this.
