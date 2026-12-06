# HomeCA — Certificate Authority & Lifecycle Management

[![Release](https://img.shields.io/github/v/release/pirish/homeCA?sort=semver&label=release)](https://github.com/pirish/homeCA/releases)
[![CI](https://github.com/pirish/homeCA/actions/workflows/ci.yml/badge.svg)](https://github.com/pirish/homeCA/actions/workflows/ci.yml)
[![Build & Publish](https://github.com/pirish/homeCA/actions/workflows/release.yml/badge.svg)](https://github.com/pirish/homeCA/actions/workflows/release.yml)
[![Container Image](https://img.shields.io/badge/ghcr.io-homeca-2496ED?logo=docker&logoColor=white)](https://github.com/pirish/homeCA/pkgs/container/homeca)
[![Helm Chart](https://img.shields.io/badge/helm-oci%3A%2F%2Fghcr.io-0F1689?logo=helm&logoColor=white)](https://github.com/pirish/homeCA/pkgs/container/charts%2Fhomeca)

**HomeCA** is a cross-platform (`bash` and `PowerShell`) OpenSSL Certificate Authority and PKI lifecycle management toolkit designed for homelabs, private networks, and Kubernetes clusters. It eliminates manual OpenSSL configuration editing while supporting multi-tier CA hierarchies, offline/hardware-backed Root CAs, automated leaf certificate issuance and renewal, OS/Java/Active Directory/mobile trust distribution, a zero-dependency Web UI & REST API, Docker packaging, and Kubernetes Helm deployment.

---

## Table of Contents

- [Key Features](#key-features)
- [Architecture Overview](#architecture-overview)
- [Prerequisites](#prerequisites)
- [Quick Start](#quick-start)
- [CLI Reference](#cli-reference)
  - [Global Options & Exit Codes](#global-options--exit-codes)
  - [Environment Variables](#environment-variables)
  - [Root CA Management](#root-ca-management)
  - [Intermediate CA Management](#intermediate-ca-management)
  - [Leaf Certificate Lifecycle & Renewal](#leaf-certificate-lifecycle--renewal)
  - [Trust Store, Java Keystores & Active Directory](#trust-store-java-keystores--active-directory)
  - [Interactive Terminal UI (TUI)](#interactive-terminal-ui-tui)
  - [PowerShell Usage (Windows & Cross-Platform)](#powershell-usage-windows--cross-platform)
- [Web Dashboard, REST API & Mobile Onboarding](#web-dashboard-rest-api--mobile-onboarding)
  - [Authentication](#authentication)
  - [Endpoint Reference](#endpoint-reference)
  - [Idempotent Automation API (Ansible / Terraform)](#idempotent-automation-api-ansible--terraform)
  - [Mobile Onboarding (iOS / iPadOS / macOS & Android)](#mobile-onboarding-ios--ipados--macos--android)
- [Docker Deployment](#docker-deployment)
- [Kubernetes Deployment (Helm Chart)](#kubernetes-deployment-helm-chart)
  - [Installing with Helm](#installing-with-helm)
  - [Production Configuration Example](#production-configuration-example)
  - [Helm Chart Values Reference](#helm-chart-values-reference)
  - [Day-2 Operations in Kubernetes](#day-2-operations-in-kubernetes)
- [Workspace Structure & Security Model](#workspace-structure--security-model)
- [CI/CD & Release Process](#cicd--release-process)
- [Development & Automated Testing](#development--automated-testing)

---

## Key Features

- **Zero Manual OpenSSL Config Editing**: Automatically renders isolated `openssl.cnf` and X.509 v3 extension files for the Root CA, Intermediate CAs, and Leaf certificates.
- **Parallel & Series (Chained) Intermediate CAs**:
  - **Parallel Intermediates**: Create multiple independent Intermediate CAs directly under the Root CA (e.g., `int-homelab`, `int-iot`, `int-vpn`) with `pathlen:0` by default.
  - **Series Intermediates**: Chain subordinate Intermediate CAs (`--parent <upstream-slug>`) under a parent Intermediate configured with `--pathlen 1` (or higher).
- **Offline / Air-Gapped Root CA & Hardware Token Support**:
  - **Removable Media Offload (`root offload` / `root restore` / `--offline-key`)**: Move the Root CA private key and portable CA state onto removable media, remove local private key material, and transiently sign Intermediate CAs via `--offline-key`.
  - **Smart Card & YubiKey Support (`root hardware-check` / `root init --hardware` / `root import-to-hardware`)**: Store and use the Root CA private key on a YubiKey PIV slot (`yubico-piv-tool` / `ykman`) or PKCS#11 Smart Card (`pkcs11-tool` / OpenSC).
  - **Two-Step Air-Gapped CSR Workflow**: Generate an Intermediate CSR (`--offline-csr`), sign on an offline host (`root sign-intermediate`), and activate (`intermediate import-cert`).
- **External Issuer & Kubernetes `cert-manager` Export**: Export an active Intermediate CA signing bundle (`intermediate.crt.pem`, `0600` `intermediate.key.pem`, Root-included `fullchain.pem`, `ca.crt.pem`, optional `.p12`) plus a ready-to-apply `cert-manager` YAML manifest (`Secret` + `ClusterIssuer`/`Issuer`) in one command.
- **OS, Java, Active Directory & Mobile Trust Distribution**:
  - **Linux (`trust install-os`)**: Auto-detects Debian/Ubuntu and RHEL/Fedora/Rocky/AlmaLinux trust anchor directories and runs trust store updates (also supports `--target-root` staging).
  - **Java (`trust java-keystore`)**: Builds `.p12` (default) or `.jks` truststores, optionally merges the host JVM's `cacerts`, or creates `0600` leaf identity keystores.
  - **Windows & Active Directory (`trust install-os` / `trust publish-ad`)**: Imports into `Cert:\<Scope>\Root` and `Cert:\<Scope>\CA`, and publishes to Active Directory (`RootCA`, `SubCA`, optional `NTAuthCA`) locally or against a remote Domain Controller.
  - **Mobile (`/enroll`)**: Serves a unified Apple Configuration Profile (`.mobileconfig`) for iOS/iPadOS/macOS, Android `.crt` downloads, and a self-contained SVG QR code.
- **Single-Step Leaf Bundles & Lifecycle Tracking**: Issue `server`, `client`, or `both` leaf certificates with DNS/IP SANs, export `fullchain.pem`, `fullchain-root.pem`, and `.p12`/`.pfx` bundles, track expiration in `$HOMECA_DIR/inventory.json`, renew without re-entering subject/SAN attributes, and revoke with automatic CRL updates.
- **Web Dashboard & Idempotent REST API (`homeca serve`)**: Zero-dependency Python 3 server operating directly on `$HOMECA_DIR` using the same exclusive lock (`.homeca.lock`) as the CLI/TUI, allowing safe concurrent CLI and Web/API usage.
- **Hardened Container & Kubernetes Helm Chart**: Non-root, read-only root filesystem compatible multi-arch (`linux/amd64`, `linux/arm64`) Alpine container and Helm chart published to GHCR OCI via GitHub Actions.
- **Dual-Mode CLI & Interactive TUI**: Scriptable non-interactive CLI flags for CI/automation plus an interactive TUI powered by [`gum`](https://github.com/charmbracelet/gum) with automatic fallback to native terminal prompts.

---

## Architecture Overview

```text
                         ┌───────────────────────────┐
                         │       HomeCA Root CA      │
                         │ (Local / Offline / YubiKey│
                         │        / SmartCard)       │
                         └─────────────┬─────────────┘
                  ┌────────────────────┴────────────────────┐
                  ▼                                         ▼
    ┌───────────────────────────┐             ┌───────────────────────────┐
    │ Parallel Intermediate CA  │             │  Parent Intermediate CA   │
    │   (e.g. int-iot, pl:0)    │             │ (e.g. int-services, pl:1) │
    └─────────────┬─────────────┘             └─────────────┬─────────────┘
                  │                                         ▼
                  │                           ┌───────────────────────────┐
                  │                           │ Subordinate Intermediate  │
                  │                           │    (e.g. int-k8s, pl:0)   │
                  │                           └──────┬────────────┬───────┘
                  ▼                                  ▼            ▼
        ┌───────────────────┐            ┌───────────────┐  ┌─────────────────┐
        │ Leaf Certificates │            │ Leaf Certs &  │  │ cert-manager    │
        │ (PEM / Fullchain  │            │ Java Keystore │  │ ClusterIssuer / │
        │  / PKCS#12 .p12)  │            │   (.p12/.jks) │  │ Issuer Manifest │
        └───────────────────┘            └───────────────┘  └─────────────────┘

   Shared $HOMECA_DIR Workspace (coordinated by advisory lock .homeca.lock)
   ├── CLI (bin/homeca, bin/homeca.ps1) & Interactive TUI
   └── Web Dashboard, REST API (/api/v1/*) & Mobile Onboarding (/enroll)
       └── Packaged in Docker (ghcr.io/pirish/homeca) & Helm (charts/homeca)
```

---

## Prerequisites

| Platform / Usage | Required | Optional |
|---|---|---|
| **Linux / macOS CLI** | `bash` (4+), `openssl`, `jq`, `coreutils`, `flock` (`util-linux`) | `python3` (for `homeca serve`), `gum` (enhanced TUI), `keytool` (JKS / system `cacerts` merge), `yubico-piv-tool`/`ykman` or `pkcs11-tool` (hardware tokens) |
| **Windows CLI** | PowerShell 5.1+ or PowerShell 7+, `openssl` in `PATH` | `python3` (for `homeca serve`), `gum`, `certutil.exe` (Active Directory publishing) |
| **Docker** | Docker Engine / Docker Compose v2 | — |
| **Kubernetes** | Kubernetes 1.24+, Helm 3.8+ (OCI support) | Ingress controller (Traefik, NGINX, etc.), `cert-manager` |

---

## Quick Start

```bash
# 1. Clone the repository and choose a workspace directory
git clone https://github.com/pirish/homeCA.git
cd homeCA
export HOMECA_DIR="./ca-workspace"

# 2. Initialize the Root CA
./bin/homeca root init --cn "HomeCA Root Authority" --org "HomeLab" --country "US" --no-encrypt

# 3. Create Intermediate Signing CAs (parallel and/or chained series)
./bin/homeca intermediate init --name "int-iot" --cn "HomeCA IoT Signing CA" --no-encrypt
./bin/homeca intermediate init --name "int-services" --cn "HomeCA Services Primary CA" --pathlen 1 --no-encrypt
./bin/homeca intermediate init --name "int-k8s" --cn "HomeCA Kubernetes CA" --parent "int-services" --pathlen 0 --no-encrypt

# 4. Issue a leaf certificate with full-chain and PKCS#12 bundles
./bin/homeca cert create \
  --ca "int-k8s" \
  --name "grafana.home.arpa" \
  --cn "grafana.home.arpa" \
  --san "DNS:grafana.home.arpa,DNS:grafana.local,IP:192.168.10.25" \
  --profile "server" \
  --days 397 \
  --full-chain \
  --include-root \
  --pkcs12 \
  --pkcs12-pass ""

# 5. Inspect expiration status
./bin/homeca renew status --expiring-within 30

# 6. Launch the Web Dashboard, Automation REST API, and Mobile Onboarding Server
export HOMECA_API_TOKEN="change-me-strong-token"
./bin/homeca serve --host 0.0.0.0 --port 8080
```

---

## CLI Reference

### Global Options & Exit Codes

```text
homeca [global-options] <command> [subcommand] [flags]
```

| Global Option | Description |
|---|---|
| `--dir <path>` | Workspace directory (default: `$HOMECA_DIR` or `./ca-workspace`) |
| `--non-interactive` | Fail fast on missing required flags instead of prompting |
| `--no-gum` | Disable `gum` and use native terminal prompts in TUI/interactive mode |
| `--passphrase-file <path>` | Path to CA private key passphrase file for encrypted CA keys |
| `--json` | Emit machine-readable JSON for `list`, `status`, and `hardware-check` commands |
| `--tui` | Launch the interactive Terminal User Interface |
| `-h, --help` | Display usage help |

| Exit Code | Constant | Meaning |
|---|---|---|
| `0` | `EXIT_OK` | Command succeeded |
| `1` | `EXIT_CRYPTO_ERR` | OpenSSL, cryptographic, or unexpected runtime error |
| `2` | `EXIT_INVALID_ARGS` | Missing/invalid arguments or unknown command |
| `3` | `EXIT_CONFLICT` | Resource already exists (use `--force` or `cert renew`) |
| `4` | `EXIT_OFFLINE_KEY` | Root CA private key is offline (supply `--offline-key` or use `--offline-csr`) |
| `5` | `EXIT_HARDWARE_UNAVAILABLE` | Hardware token tools or device not detected |
| `6` | `EXIT_TRUST_PRIVILEGE` | Insufficient privileges to modify OS/AD trust stores |

### Environment Variables

| Variable | Default | Description |
|---|---|---|
| `HOMECA_DIR` | `./ca-workspace` (Docker/K8s: `/var/lib/homeca`) | Path to the HomeCA workspace directory |
| `HOMECA_BIND_HOST` | `127.0.0.1` (Docker/K8s: `0.0.0.0`) | Bind address for `homeca serve` |
| `HOMECA_BIND_PORT` | `8080` | Bind TCP port for `homeca serve` |
| `HOMECA_API_TOKEN` | *(empty — auth disabled)* | Shared secret protecting mutating API/Web endpoints and private key/PKCS#12 downloads |
| `HOMECA_PASSPHRASE_FILE` | *(unset)* | Path to passphrase file passed to OpenSSL `-passin file:<path>` |
| `HOMECA_NON_INTERACTIVE` | `0` | Set to `1` to disable all interactive prompts |
| `HOMECA_NO_GUM` | `0` | Set to `1` to force native terminal menus instead of `gum` |
| `HOMECA_OUTPUT_JSON` | `0` | Set to `1` for JSON output on supported commands |

---

### Root CA Management

| Command | Key Flags | Description |
|---|---|---|
| `root init` | `--cn`, `--org`, `--country`, `--key-type` (`ecdsa-p384`/`rsa-4096`), `--days`, `--no-encrypt`, `--hardware <yubikey\|smartcard>`, `--slot <9c>`, `--force` | Initialize workspace and generate the Root CA |
| `root offload` | `--to <dir>`, `--force` | Move Root CA private key and portable state to removable/offline media and remove the local key |
| `root restore` | `--from <dir>` | Restore the Root CA private key from offline storage back into `$HOMECA_DIR` |
| `root hardware-check` | `--provider <auto\|yubikey\|smartcard>` | Verify host readiness for YubiKey PIV (`yubico-piv-tool`/`ykman`) or PKCS#11 Smart Card (`pkcs11-tool`) |
| `root import-to-hardware` | `--provider <yubikey\|smartcard>`, `--slot <9c>`, `--offline-key <dir>`, `--remove-local` | Import an existing Root CA private key onto a hardware token slot |
| `root sign-intermediate` | `--csr <path>`, `--out <path>`, `--days`, `--pathlen`, `--offline-key <dir>`, `--hardware`, `--slot` | Sign an Intermediate CA CSR using the Root CA |
| `root crl` | `--offline-key <dir>` | Generate/update the Root CA Certificate Revocation List |

```bash
# Offload Root CA private key to an encrypted USB drive
./bin/homeca root offload --to "/mnt/usb/homeca-offline-root"

# Sign a new Intermediate directly from the mounted USB without restoring locally
./bin/homeca intermediate init \
  --name "int-dmz" \
  --cn "HomeCA DMZ Signing CA" \
  --offline-key "/mnt/usb/homeca-offline-root" \
  --no-encrypt

# Restore Root CA private key locally if needed
./bin/homeca root restore --from "/mnt/usb/homeca-offline-root"

# Hardware token readiness & import to YubiKey PIV slot 9c
./bin/homeca root hardware-check --provider auto
./bin/homeca root import-to-hardware --provider yubikey --slot 9c --remove-local
```

---

### Intermediate CA Management

| Command | Key Flags | Description |
|---|---|---|
| `intermediate init` | `--name`, `--cn`, `--parent <root\|slug>`, `--pathlen <0..N>`, `--days`, `--key-type`, `--offline-csr`, `--offline-key <dir>`, `--hardware`, `--slot`, `--no-encrypt`, `--force` | Create a parallel or subordinate (series) Intermediate Signing CA |
| `intermediate import-cert` | `--name`, `--cert <path>`, `--root-cert <path>` | Import a signed Intermediate certificate to activate a `PendingCSR` CA |
| `intermediate export` | `--name`, `--out-dir <dir>`, `--exclude-root`, `--encrypt-key`, `--pkcs12`, `--pkcs12-pass`, `--cert-manager`, `--manifest-out`, `--issuer-kind <ClusterIssuer\|Issuer>`, `--issuer-name`, `--secret-name`, `--namespace`, `--force` | Export Intermediate CA issuer bundle and/or Kubernetes `cert-manager` manifest |
| `intermediate list` | *(uses global `--json`)* | List all Intermediate CAs with parent, pathlen, status, and expiration |

#### Two-Step Air-Gapped Intermediate Signing Workflow

```bash
# Step 1 (Online host): Generate Intermediate key & CSR (status: PendingCSR)
./bin/homeca intermediate init --name "int-vpn" --cn "HomeCA VPN CA" --offline-csr --no-encrypt

# Step 2 (Air-gapped Root host): Sign the CSR
./bin/homeca root sign-intermediate \
  --csr "$HOMECA_DIR/intermediates/int-vpn/csr/intermediate.csr.pem" \
  --out "/tmp/int-vpn.crt.pem" \
  --pathlen 0

# Step 3 (Online host): Import the signed certificate to activate the Intermediate CA
./bin/homeca intermediate import-cert --name "int-vpn" --cert "/tmp/int-vpn.crt.pem"
```

#### Exporting an Intermediate CA for Kubernetes `cert-manager`

```bash
./bin/homeca intermediate export \
  --name "int-k8s" \
  --out-dir "./export-k8s-issuer" \
  --cert-manager \
  --issuer-kind "ClusterIssuer" \
  --issuer-name "homelab-cluster-issuer" \
  --secret-name "homelab-ca-secret" \
  --namespace "cert-manager"

kubectl apply -f ./export-k8s-issuer/cert-manager-issuer.yaml
```

The export directory contains `intermediate.crt.pem`, `0600` `intermediate.key.pem`, `fullchain.pem` (Intermediate + upstream chain + Root unless `--exclude-root` is set), `ca.crt.pem`, optional `intermediate.p12`, and `cert-manager-issuer.yaml` (`0600`).

---

### Leaf Certificate Lifecycle & Renewal

| Command | Key Flags | Description |
|---|---|---|
| `cert create` | `--ca`, `--name`, `--cn`, `--san "DNS:...,IP:..."`, `--profile <server\|client\|both>`, `--days`, `--key-type`, `--full-chain`, `--include-root`, `--pkcs12`, `--pkcs12-pass`, `--out-dir`, `--no-encrypt`, `--force` | Issue a leaf certificate and optionally export chain / PKCS#12 bundles |
| `cert export-chain` | `--ca`, `--name`, `--include-root`, `--pkcs12`, `--pkcs12-pass`, `--out-dir` | Export full chain (`fullchain.pem`, `fullchain-root.pem`) and/or `.p12` for an existing leaf cert |
| `cert renew` | `--ca`, `--name`, `--days`, `--reuse-key`, `--revoke-old`, `--full-chain`, `--include-root`, `--pkcs12`, `--pkcs12-pass` | Renew an existing leaf cert preserving subject, SANs, and profile |
| `cert revoke` | `--ca`, `--name` or `--serial`, `--reason` | Revoke a certificate and regenerate the issuing Intermediate CA's CRL |
| `cert list` | *(uses global `--json`)* | List all issued certificates |
| `renew status` | `--ca`, `--expiring-within <days>`, `--only-expiring` | Inspect expiration status (`Active`, `ExpiringSoon`, `Expired`, `Revoked`) |

```bash
# Check for certificates expiring within 30 days (JSON output for monitoring scripts)
./bin/homeca --json renew status --expiring-within 30 --only-expiring

# Renew with automatic key rotation (default; keeps old cert active during rollout)
./bin/homeca cert renew --ca "int-k8s" --name "grafana.home.arpa" --full-chain

# Renew reusing the existing private key and immediately revoking the previous certificate
./bin/homeca cert renew --ca "int-k8s" --name "grafana.home.arpa" --reuse-key --revoke-old

# Revoke a compromised certificate and update the Intermediate CRL
./bin/homeca cert revoke --ca "int-k8s" --name "grafana.home.arpa" --reason "keyCompromise"
```

---

### Trust Store, Java Keystores & Active Directory

| Command | Key Flags | Description |
|---|---|---|
| `trust install-os` | `--distro <debian\|rhel>`, `--target-root <dir>`, `--root-only`, `--ca <slug>`, `--prefix <name>`, `--no-update`, `--scope <LocalMachine\|CurrentUser>` | Install Root CA and active Intermediate CAs into Linux or Windows OS trust stores |
| `trust java-keystore` | `--out <file>`, `--format <pkcs12\|jks>`, `--storepass <pass>`, `--root-only`, `--ca <slug>`, `--leaf <slug>`, `--alias <name>`, `--merge-system-cacerts`, `--force` | Generate a Java truststore or `0600` leaf identity keystore |
| `trust publish-ad` | `--dc <hostname>`, `--root-only`, `--ca <slug>`, `--ntauth` | Publish CA certificates to Active Directory (`RootCA`, `SubCA`, optional `NTAuthCA`) |

```bash
# Linux: Auto-detect Debian/Ubuntu or RHEL/Fedora/Rocky/AlmaLinux and install trust anchors
sudo HOMECA_DIR="./ca-workspace" ./bin/homeca trust install-os

# Stage trust anchors into a container/chroot rootfs without invoking host update commands
./bin/homeca trust install-os --distro debian --target-root /tmp/rootfs-staging --root-only --no-update

# Standalone Java PKCS#12 truststore (Root + active Intermediates)
./bin/homeca trust java-keystore --out ./homeca-truststore.p12 --storepass "changeit"

# Java truststore merged with host JVM system cacerts
./bin/homeca trust java-keystore --out ./merged-cacerts.p12 --storepass "changeit" --merge-system-cacerts

# Java identity keystore containing leaf cert + private key + full chain (0600)
./bin/homeca trust java-keystore --out ./grafana-keystore.p12 --ca "int-k8s" --leaf "grafana.home.arpa" --storepass "changeit"
```

```powershell
# Windows: Import Root CA (Cert:\LocalMachine\Root) and active Intermediates (Cert:\LocalMachine\CA)
./bin/homeca.ps1 trust install-os --scope LocalMachine

# Active Directory: Publish RootCA, SubCA, and NTAuthCA to a Domain Controller
./bin/homeca.ps1 trust publish-ad --dc "dc01.corp.home.arpa" --ntauth
```

---

### Interactive Terminal UI (TUI)

Running `homeca` with no arguments (or `homeca tui` / `homeca --tui`) opens an interactive menu for initializing CAs, issuing/renewing/revoking certificates, exporting bundles, and managing trust stores. It automatically uses [`gum`](https://github.com/charmbracelet/gum) when available and falls back to native shell prompts otherwise.

```bash
./bin/homeca              # Launch interactive TUI
./bin/homeca --no-gum tui # Force native terminal prompts
```

---

### PowerShell Usage (Windows & Cross-Platform)

`bin/homeca.ps1` mirrors the Bash CLI and operates on the same workspace format so Linux, macOS, and Windows hosts can share a workspace seamlessly:

```powershell
./bin/homeca.ps1 root init --cn "HomeCA Root Authority" --no-encrypt
./bin/homeca.ps1 intermediate init --name "int-win" --cn "HomeCA Windows Intermediate" --no-encrypt
./bin/homeca.ps1 cert create --ca "int-win" --cn "iis.home.arpa" --san "DNS:iis.home.arpa" --full-chain --pkcs12
./bin/homeca.ps1 renew status --expiring-within 30
```

---

## Web Dashboard, REST API & Mobile Onboarding

Start the zero-dependency Python 3 server with `homeca serve`:

```bash
export HOMECA_DIR="./ca-workspace"
export HOMECA_API_TOKEN="my-automation-token"
./bin/homeca serve --host 0.0.0.0 --port 8080
```

### Authentication

When `HOMECA_API_TOKEN` (or `--api-token`) is set, all `POST` endpoints (except `/login`) and sensitive downloads (`artifact=key` and `artifact=p12`) require constant-time token verification via any of:

- `Authorization: Bearer <token>` header
- `X-API-Key: <token>` header
- `homeca_token` HTTP-only session cookie (set via Web UI `POST /login`)

Public read-only endpoints (health check, CA certificates, public leaf certs, and `/enroll` mobile trust profiles) remain accessible for device onboarding and monitoring.

### Endpoint Reference

| Method | Path | Auth Required | Description |
|---|---|---|---|
| `GET` | `/` | No (mutations require login) | Web Dashboard (CA hierarchy, certificate inventory, downloads, issuance/renewal/revocation forms) |
| `GET` | `/api/v1/health` | No | Health check returning `status`, `initialized`, `ca_count`, `auth_required` |
| `GET` | `/api/v1/cas` | No | JSON list of Root and Intermediate CAs with metadata and download links |
| `GET` | `/api/v1/cas/<ca_id>/download?artifact=cert\|chain` | No | Download CA certificate or chain PEM |
| `GET` | `/api/v1/certs` | No | List leaf certificates (supports `?ca=`, `?status=`, `?expiring_within=30`) |
| `GET` | `/api/v1/renew/status` | No | Expiration status inventory (`?expiring_within=30`) |
| `GET` | `/api/v1/certs/<ca_id>/<slug>/download?artifact=...` | Only for `key`, `p12` | Download `cert`, `chain`, `fullchain`, `fullchain-root`, `key`, or `p12` |
| `GET` | `/api/v1/trust/java-keystore` | No | Download Java PKCS#12 truststore (default password `changeit`) |
| `POST` | `/api/v1/trust/java-keystore` | Yes | Generate custom Java truststore (`{"storepass": "...", "format": "pkcs12\|jks"}`) |
| `POST` | `/api/v1/root/init` | Yes | Initialize the Root CA |
| `POST` | `/api/v1/intermediates` | Yes | Create a new Intermediate CA |
| `POST` | `/api/v1/certs` | Yes | Issue or idempotently `ensure` a leaf certificate with inline PEM artifacts |
| `POST` | `/api/v1/certs/<ca_id>/<slug>/renew` | Yes | Renew an existing leaf certificate (`days`, `reuse_key`, `revoke_old`) |
| `POST` | `/api/v1/certs/<ca_id>/<slug>/revoke` | Yes | Revoke an issued certificate (`reason`) |
| `GET` | `/enroll` | No | Mobile & device trust onboarding page with QR code and setup instructions |
| `GET` | `/enroll/ios.mobileconfig` | No | Unified Apple Configuration Profile bundling Root + active Intermediate CAs |
| `GET` | `/enroll/android/<root\|bundle\|ca_id>.crt` | No | Android X.509 CA certificate (`application/x-x509-ca-cert`) |
| `GET` | `/enroll/qr.svg` | No | Self-contained SVG QR code pointing to `/enroll` |

### Idempotent Automation API (Ansible / Terraform)

`POST /api/v1/certs` supports declarative `ensure: true` and `renew_within_days` semantics so Ansible playbooks, Terraform providers, or cron jobs can safely converge certificate state:

```bash
curl -sS -X POST http://127.0.0.1:8080/api/v1/certs \
  -H "Authorization: Bearer ${HOMECA_API_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "ca": "int-k8s",
    "name": "vault.home.arpa",
    "cn": "vault.home.arpa",
    "san": "DNS:vault.home.arpa,IP:10.0.10.20",
    "profile": "server",
    "days": 397,
    "ensure": true,
    "renew_within_days": 30
  }' | jq .
```

The response returns `action` (`"created"`, `"existing"`, or `"renewed"`), the `certificate` record, and inline `artifacts` (`cert_pem`, `chain_pem`, `fullchain_pem`, `fullchain_root_pem`, and `key_pem`).

### Mobile Onboarding (iOS / iPadOS / macOS & Android)

Open `http://<host>:8080/enroll` (or scan the QR code at `/enroll/qr.svg`) from any mobile device:

- **iOS / iPadOS / macOS**: Tap **Install Apple Trust Profile** (`/enroll/ios.mobileconfig`), install under **Settings → Profile Downloaded**, then enable full trust under **Settings → General → About → Certificate Trust Settings**.
- **Android**: Download `/enroll/android/root.crt` (or `/enroll/android/bundle.crt` / individual Intermediate `.crt` files) and install via **Settings → Security → Encryption & credentials → Install a certificate → CA certificate**.

---

## Docker Deployment

Pre-built multi-architecture images (`linux/amd64`, `linux/arm64`) are published to GitHub Container Registry:

```bash
# Pull the latest stable release image
docker pull ghcr.io/pirish/homeca:latest

# Or run via Docker Compose from a local checkout
HOMECA_DIR="./ca-workspace" HOMECA_API_TOKEN="my-automation-token" docker compose up -d
```

The container runs as non-root user `1000:1000`, includes a `/api/v1/health` `HEALTHCHECK`, and supports a read-only root filesystem:

```bash
docker run -d \
  --name homeca \
  --read-only \
  --tmpfs /tmp \
  -p 8080:8080 \
  -e HOMECA_API_TOKEN="my-automation-token" \
  -v "$(pwd)/ca-workspace:/var/lib/homeca" \
  ghcr.io/pirish/homeca:latest

# Run CLI commands directly inside the running container against the same workspace
docker exec -it homeca homeca renew status
```

---

## Kubernetes Deployment (Helm Chart)

The Helm chart lives in [`charts/homeca`](charts/homeca) and is published as an OCI artifact to `oci://ghcr.io/pirish/charts/homeca` alongside each container image release.

### Installing with Helm

```bash
# Install the latest stable release from GHCR OCI
helm upgrade --install homeca oci://ghcr.io/pirish/charts/homeca \
  --namespace homeca --create-namespace \
  --set homeca.auth.apiToken="my-automation-token" \
  --set persistence.size=1Gi

# Install the latest development build from main (prerelease chart)
helm upgrade --install homeca oci://ghcr.io/pirish/charts/homeca \
  --devel \
  --namespace homeca --create-namespace

# Install directly from a local checkout
helm upgrade --install homeca ./charts/homeca \
  --namespace homeca --create-namespace
```

### Production Configuration Example

For GitOps and production clusters, pre-create a Secret for `HOMECA_API_TOKEN` (and optionally a CA passphrase Secret if your CA keys are encrypted) and pass a custom `values-prod.yaml`:

```bash
kubectl create namespace homeca
kubectl -n homeca create secret generic homeca-auth \
  --from-literal=api-token="$(openssl rand -hex 32)"
```

```yaml
# values-prod.yaml
homeca:
  auth:
    existingSecret: homeca-auth
    existingSecretKey: api-token
  # Optional: mount a passphrase file for encrypted CA keys
  # passphrase:
  #   existingSecret: homeca-ca-passphrase
  #   existingSecretKey: passphrase

persistence:
  enabled: true
  storageClass: "local-path"
  size: 2Gi

ingress:
  enabled: true
  className: traefik
  annotations:
    cert-manager.io/cluster-issuer: homelab-cluster-issuer
  hosts:
    - host: homeca.home.arpa
      paths:
        - path: /
          pathType: Prefix
  tls:
    - secretName: homeca-tls
      hosts:
        - homeca.home.arpa

networkPolicy:
  enabled: true
```

```bash
helm upgrade --install homeca oci://ghcr.io/pirish/charts/homeca \
  --namespace homeca \
  -f values-prod.yaml
```

### Helm Chart Values Reference

All values are validated by [`charts/homeca/values.schema.json`](charts/homeca/values.schema.json).

| Parameter | Default | Description |
|---|---|---|
| `replicaCount` | `1` | Number of replicas (keep at `1` with `ReadWriteOnce` PVC and `.homeca.lock`) |
| `image.repository` | `ghcr.io/pirish/homeca` | Container image repository |
| `image.tag` | `""` *(Chart `appVersion`)* | Container image tag override |
| `image.pullPolicy` | `IfNotPresent` | Kubernetes image pull policy |
| `imagePullSecrets` | `[]` | Image pull secrets for private registries |
| `strategy.type` | `Recreate` | Deployment update strategy (`Recreate` avoids RWO PVC multi-attach deadlocks) |
| `serviceAccount.create` | `true` | Create a dedicated ServiceAccount |
| `serviceAccount.automount` | `false` | Disable Kubernetes API token automounting by default |
| `podSecurityContext` | `runAsNonRoot: true`, UID/GID/fsGroup `1000`, `RuntimeDefault` seccomp | Pod-level security context |
| `securityContext` | `allowPrivilegeEscalation: false`, `readOnlyRootFilesystem: true`, `drop: [ALL]` | Container-level security context (`/tmp` is mounted as an `emptyDir`) |
| `homeca.workspaceDir` | `/var/lib/homeca` | Workspace mount path (`HOMECA_DIR`) |
| `homeca.bindHost` | `0.0.0.0` | Server bind address (`HOMECA_BIND_HOST`) |
| `homeca.containerPort` | `8080` | Server HTTP port (`HOMECA_BIND_PORT`) |
| `homeca.auth.apiToken` | `""` | Inline API token (chart creates a Secret and adds `checksum/secret` pod annotation) |
| `homeca.auth.existingSecret` | `""` | Pre-existing Secret name holding `HOMECA_API_TOKEN` |
| `homeca.auth.existingSecretKey` | `api-token` | Key inside the auth Secret |
| `homeca.passphrase.existingSecret` | `""` | Optional Secret containing CA key passphrase file (`HOMECA_PASSPHRASE_FILE`) |
| `homeca.passphrase.existingSecretKey` | `passphrase` | Key inside the passphrase Secret |
| `homeca.passphrase.mountPath` | `/var/run/secrets/homeca` | Read-only mount path (`0400`) for passphrase file |
| `service.type` | `ClusterIP` | Kubernetes Service type (`ClusterIP`, `NodePort`, `LoadBalancer`) |
| `service.port` | `8080` | Service port |
| `service.nodePort` | `null` | Static NodePort (`30000-32767`) when using `NodePort` |
| `ingress.enabled` | `false` | Enable Kubernetes Ingress |
| `ingress.className` | `""` | IngressClass name |
| `ingress.annotations` | `{}` | Ingress annotations |
| `ingress.hosts` | `homeca.home.arpa` (`/`) | Ingress host and path rules |
| `ingress.tls` | `[]` | Ingress TLS secret/host entries |
| `persistence.enabled` | `true` | Enable PVC storage (`emptyDir` used when `false`) |
| `persistence.existingClaim` | `""` | Use a pre-existing PVC |
| `persistence.storageClass` | `""` | StorageClass name (`""` = cluster default, `"-"` = disable dynamic provisioning) |
| `persistence.accessModes` | `["ReadWriteOnce"]` | PVC access modes |
| `persistence.size` | `1Gi` | Requested PVC size |
| `resources` | `requests: 50m/64Mi`, `limits: 500m/256Mi` | CPU and memory requests/limits |
| `probes.{startup,liveness,readiness}` | enabled against `/api/v1/health` | HTTP probe settings |
| `networkPolicy.enabled` | `false` | Create a Kubernetes `NetworkPolicy` restricting pod ingress/egress |
| `networkPolicy.ingressFrom` | `[]` | Allowed `NetworkPolicyPeer` ingress sources (empty allows any source to HTTP port) |
| `networkPolicy.allowDNS` | `true` | Allow outbound DNS (`UDP/TCP 53`) |
| `extraEnv` / `extraEnvFrom` | `[]` | Additional container environment variables |
| `extraVolumes` / `extraVolumeMounts` | `[]` | Additional volumes and mounts |
| `nodeSelector` / `tolerations` / `affinity` | `{}` / `[]` / `{}` | Pod scheduling constraints |

### Day-2 Operations in Kubernetes

```bash
# Verify deployment health with the built-in Helm test hook
helm test homeca --namespace homeca

# Run CLI commands or interactive TUI against the persistent workspace PVC
kubectl --namespace homeca exec -it deploy/homeca -- homeca renew status
kubectl --namespace homeca exec -it deploy/homeca -- homeca intermediate list

# Back up the entire CA workspace from the running pod (encrypt/store backups securely!)
kubectl --namespace homeca exec deploy/homeca -- tar -czf - -C /var/lib/homeca . > homeca-backup.tar.gz
```

---

## Workspace Structure & Security Model

All CA state lives in a portable, self-contained `$HOMECA_DIR` directory:

```text
$HOMECA_DIR/
├── .homeca.lock                       # Exclusive advisory lock shared by CLI, TUI, and Web/API
├── inventory.json                     # Issued certificate metadata and lifecycle tracking
├── audit.jsonl                        # Structured JSONL audit log of CA and API actions
├── root/
│   ├── ca-meta.json                   # Root CA metadata & storage_mode (local / offline / hardware)
│   ├── openssl.cnf                    # Rendered Root CA OpenSSL config
│   ├── certs/ca.crt.pem               # Root CA certificate
│   ├── crl/                           # Root CA CRLs
│   └── private/ca.key.pem             # Root CA private key (0700 dir, 0600 key; absent when offloaded)
└── intermediates/
    └── <slug>/
        ├── ca-meta.json               # Intermediate CA metadata (parent_id, pathlen, status)
        ├── openssl.cnf                # Rendered Intermediate CA OpenSSL config
        ├── certs/
        │   ├── intermediate.crt.pem   # Intermediate CA certificate
        │   └── chain.pem              # Ordered upstream CA chain
        ├── crl/                       # Intermediate CA CRLs
        ├── private/                   # Intermediate CA private key (0700 dir, 0600 key)
        └── issued/<leaf-slug>/
            ├── certs/                 # .crt.pem, .fullchain.pem, .fullchain-root.pem, .p12
            └── private/               # Leaf private key (0700 dir, 0600 key)
```

**Security Highlights**:
- Private key directories are created with mode `0700`; private keys, `.p12` identity archives, and `cert-manager` Secret manifests are locked to `0600`.
- Concurrent CLI/TUI and Web/API mutations serialize through `flock` on `$HOMECA_DIR/.homeca.lock` to prevent serial collisions or JSON corruption.
- Every mutating CLI/API action and failed authentication attempt is recorded in `$HOMECA_DIR/audit.jsonl`.
- Container images run as non-root (`1000:1000`) and work with Kubernetes `readOnlyRootFilesystem: true`, `allowPrivilegeEscalation: false`, and `capabilities.drop: ["ALL"]`.

---

## CI/CD & Release Process

HomeCA ships with two GitHub Actions workflows under [`.github/workflows/`](.github/workflows):

1. **[CI (`.github/workflows/ci.yml`)](.github/workflows/ci.yml)** — Runs on every pull request and push to `main`:
   - Executes the full automated Bash test suite (`./tests/run-tests.sh`).
   - Runs `helm lint --strict charts/homeca` and validates rendered Kubernetes YAML across multiple configurations.
   - Builds the Docker image and runs an end-to-end smoke test (`root init`, `intermediate init`, `cert create`, and `homeca serve` `/api/v1/health`) with `--read-only --tmpfs /tmp`.
2. **[Build & Publish (`.github/workflows/release.yml`)](.github/workflows/release.yml)** — Runs on semver tags (`v*.*.*`), pushes to `main`, and manual `workflow_dispatch`:
   - Builds and pushes multi-arch (`linux/amd64`, `linux/arm64`) container images to `ghcr.io/<owner>/homeca` with BuildKit provenance and SBOM attestations.
   - Packages `charts/homeca` with matching `--version` and `--app-version` and pushes it to `oci://ghcr.io/<owner>/charts/homeca`.
   - On version tags (`v*.*.*`), publishes semantic tags (`X.Y.Z`, `X.Y`, `X`, `latest` for stable releases) and creates/updates a GitHub Release with the packaged `.tgz` chart attached.
   - On `main`, publishes `main` / `sha-<short>` images and a SemVer prerelease chart (`<base>-main.g<shortsha>`).

To cut a new release:

```bash
git tag -a v0.1.0 -m "Release v0.1.0"
git push origin v0.1.0
```

---

## Development & Automated Testing

```bash
# Run the complete unit, contract, and integration test suite
./tests/run-tests.sh

# Run a filtered subset of tests (e.g., Helm chart or web API tests)
./tests/run-tests.sh helm
./tests/run-tests.sh 004

# Lint and preview Helm chart templates locally
helm lint --strict charts/homeca
helm template homeca charts/homeca
```

```powershell
# Run PowerShell test suite on Windows / PowerShell Core
./tests/Run-Tests.ps1
```
