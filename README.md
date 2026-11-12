# HomeCA — Certificate Authority & Lifecycle Management

HomeCA is a cross-platform scripting toolkit (`bash` and `powershell`) that eliminates the complexity of bootstrapping an OpenSSL Certificate Authority foundation, managing **parallel** and **series (chained)** Intermediate Signing CAs, issuing end-entity certificates with full-chain and PKCS#12 exports, and tracking certificate renewals and revocations.

## Key Features

- **Zero Manual Config Editing**: Automatically renders isolated, pre-configured `openssl.cnf` and X.509 v3 extension files for the Root CA, Intermediate CAs, and Leaf certificates.
- **Parallel & Series Intermediate CAs**:
  - **Parallel Intermediates**: Create multiple independent Intermediate CAs directly under the Root CA (e.g., `int-homelab`, `int-iot`, `int-vpn`) with `pathlen:0` by default.
  - **Series (Chained) Intermediates**: Create multi-tier subordinate Intermediate CAs (`--parent <upstream-slug>`) under a parent Intermediate CA configured with `--pathlen 1` (or higher).
- **Offline / Air-Gapped Root CA & Hardware Token Support**:
  - **Removable Media Offload (`root offload` / `root restore` / `--offline-key`)**: Move the Root CA private key and portable CA state to an external USB/removable drive, remove the private key from the local workspace, and sign new Intermediate CAs transiently via `--offline-key` without leaving key residue behind.
  - **Smart Card & YubiKey Support (`root hardware-check` / `root init --hardware` / `root import-to-hardware`)**: Store and use the Root CA private key on a YubiKey PIV slot (`yubico-piv-tool` / `ykman`) or PKCS#11 Smart Card (`pkcs11-tool` / OpenSC) when host libraries are installed.
  - **Two-Step Air-Gapped CSR Workflow**: Generate an Intermediate CSR (`--offline-csr`), sign on an air-gapped host (`root sign-intermediate`), and import (`intermediate import-cert`).
- **Intermediate CA Issuer Bundle & Kubernetes `cert-manager` Export**: Export an active Intermediate Signing CA (`intermediate.crt.pem`, unencrypted `0600` `intermediate.key.pem`, Root-included `fullchain.pem`, `ca.crt.pem`, and optional `intermediate.p12`) plus a ready-to-apply Kubernetes `cert-manager` YAML manifest (`Secret` + `ClusterIssuer`/`Issuer`) in a single command.
- **OS Trust Store Import, Java Keystores & Active Directory Distribution**:
  - **Linux OS Trust Anchors (`trust install-os`)**: Auto-detects Debian/Ubuntu (`/usr/local/share/ca-certificates` + `update-ca-certificates`) and RHEL/Fedora/Rocky/AlmaLinux (`/etc/pki/ca-trust/source/anchors` + `update-ca-trust extract`) to install the Root CA and active Intermediate CAs as OS trust anchors.
  - **Java Truststore & Keystore Generation (`trust java-keystore`)**: Generates standalone `.p12` PKCS#12 (default) or legacy `.jks` truststores (`keytool` or OpenSSL `-jdktrust anyExtendedKeyUsage`), optionally merges the host JVM's default `cacerts` (`--merge-system-cacerts`), or packages a leaf certificate + private key + full chain into a `0600` Java identity keystore (`--leaf <slug>`).
  - **Windows Certificate Store & Active Directory Distribution (`trust install-os` / `trust publish-ad`)**: Imports the Root CA (`Cert:\<Scope>\Root`) and active Intermediate CAs (`Cert:\<Scope>\CA`) on Windows, and publishes CA certificates to Active Directory (`RootCA`, `SubCA`, and optional `NTAuthCA` containers via `certutil -dspublish`) locally or against a remote Domain Controller (`--dc <hostname>`).
- **Single-Step Leaf Full-Chain & PKCS#12 Export**: Issue `server`, `client`, or `both` leaf certificates with DNS and IP Subject Alternative Names (SANs), and export ordered `fullchain.pem`, `fullchain-root.pem`, and `.p12`/`.pfx` bundles during creation or on demand.
- **Renewal Tracking & Single-Command Renewal**: Tracks all issued certificates in `$HOMECA_DIR/inventory.json`, flags expiring certificates (`ExpiringSoon`), and renews certificates in a single command without re-entering subject or SAN attributes (rotating private keys by default or preserving keys via `--reuse-key`).
- **Web Application, Automation REST API, Mobile Onboarding & Docker Container**:
  - **Web Dashboard (`homeca serve`)**: Zero-dependency Python 3 web server operating on the shared `$HOMECA_DIR` workspace (while keeping CLI and TUI as the primary interfaces). Displays the CA hierarchy and leaf certificate inventory with live expiration status, offers one-click downloads (`.crt.pem`, `fullchain.pem`, `fullchain-root.pem`, `.p12`, Java truststore), and provides forms to issue, renew, or revoke leaf certificates and create Intermediate CAs.
  - **Ansible & Terraform Automation API (`/api/v1/...`)**: Versioned REST/JSON API with idempotent `ensure` semantics (`POST /api/v1/certs`) returning inline `cert_pem`, `chain_pem`, `fullchain_pem`, `fullchain_root_pem`, and `key_pem` alongside certificate metadata, protected by optional Bearer / API-key authentication (`HOMECA_API_TOKEN`).
  - **Android & iOS/iPadOS Mobile Onboarding (`/enroll`)**: Serves a unified Apple Configuration Profile (`/enroll/ios.mobileconfig`, `application/x-apple-aspen-config`) bundling the Root CA and active Intermediate CAs, Android `.crt` downloads (`/enroll/android/<ca_id>.crt`, `application/x-x509-ca-cert`), and a self-contained SVG QR code (`/enroll/qr.svg`).
  - **Docker Container Packaging (`Dockerfile` & `compose.yaml`)**: Packages the HomeCA CLI, TUI, and Web/API server in an Alpine container with `$HOMECA_DIR` mounted at `/var/lib/homeca`.
- **Dual-Mode CLI & Interactive TUI**: Scriptable non-interactive CLI flags for automation plus an interactive Terminal User Interface (TUI) powered by [`gum`](https://github.com/charmbracelet/gum) when installed, with automatic fallback to native terminal menus when `gum` is absent.

---

## Quick Start

### 1. Initialize Root CA and Intermediate CAs

```bash
export HOMECA_DIR="./ca-workspace"

# Initialize Root CA
./bin/homeca root init --cn "HomeCA Root Authority" --org "HomeLab" --country "US" --no-encrypt

# Create a parallel Intermediate CA (leaf-signing only, pathlen:0 default)
./bin/homeca intermediate init --name "int-iot" --cn "HomeCA IoT Signing CA" --no-encrypt

# Create a series-capable parent Intermediate CA (pathlen:1) and a subordinate Intermediate CA
./bin/homeca intermediate init --name "int-services" --cn "HomeCA Services Primary CA" --pathlen 1 --no-encrypt
./bin/homeca intermediate init --name "int-k8s" --cn "HomeCA Kubernetes CA" --parent "int-services" --pathlen 0 --no-encrypt
```

### 2. Issue a Leaf Certificate with Full-Chain & PKCS#12 Export

```bash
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
```

### 3. Track Expirations, Renew, and Revoke

```bash
# View certificate inventory and check for certificates expiring within 30 days
./bin/homeca renew status --expiring-within 30

# Renew an existing certificate (rotates key by default, preserves SANs & profile, keeps old cert active)
./bin/homeca cert renew --ca "int-k8s" --name "grafana.home.arpa" --full-chain

# Renew while reusing existing private key and immediately revoking the old certificate
./bin/homeca cert renew --ca "int-k8s" --name "grafana.home.arpa" --reuse-key --revoke-old

# Revoke a certificate and update the Intermediate CA CRL
./bin/homeca cert revoke --ca "int-k8s" --name "grafana.home.arpa" --reason "keyCompromise"
```

### 4. Export Intermediate CA for External Issuers & Kubernetes `cert-manager`

```bash
# Export Intermediate CA signing bundle (intermediate.crt.pem, 0600 intermediate.key.pem,
# Root-included fullchain.pem, ca.crt.pem) + Kubernetes cert-manager ClusterIssuer YAML manifest
./bin/homeca intermediate export \
  --name "int-k8s" \
  --out-dir "./export-k8s-issuer" \
  --cert-manager \
  --issuer-kind "ClusterIssuer" \
  --issuer-name "homelab-cluster-issuer" \
  --secret-name "homelab-ca-secret" \
  --namespace "cert-manager"

# Apply to Kubernetes cluster
kubectl apply -f ./export-k8s-issuer/cert-manager-issuer.yaml
```

### 5. Offline Root CA Storage, Removable Media & YubiKey / Smart Card

```bash
# Offload Root CA private key and portable state to an external USB / offline directory
./bin/homeca root offload --to "/mnt/usb/homeca-offline-root"

# Sign a new Intermediate CA directly from the mounted offline Root CA without restoring the key locally
./bin/homeca intermediate init \
  --name "int-dmz" \
  --cn "HomeCA DMZ Signing CA" \
  --offline-key "/mnt/usb/homeca-offline-root" \
  --no-encrypt

# Restore Root CA key to local workspace if needed
./bin/homeca root restore --from "/mnt/usb/homeca-offline-root"

# Check host readiness for YubiKey PIV / Smart Card PKCS#11 hardware tokens
./bin/homeca root hardware-check --provider auto

# Import Root CA key onto a YubiKey slot (9c) and remove the local file key
./bin/homeca root import-to-hardware --provider yubikey --slot 9c --remove-local
```

### 6. Two-Step Air-Gapped Root CA Workflow

```bash
# Step 1 (Active Host): Generate Intermediate key & CSR without needing Root CA private key
./bin/homeca intermediate init --name "int-vpn" --cn "HomeCA VPN CA" --offline-csr --no-encrypt

# Step 2 (Offline Root Host): Sign the Intermediate CSR
./bin/homeca root sign-intermediate \
  --csr "$HOMECA_DIR/intermediates/int-vpn/csr/intermediate.csr.pem" \
  --out "/tmp/int-vpn.crt.pem" \
  --pathlen 0

# Step 3 (Active Host): Import signed certificate and activate Intermediate CA
./bin/homeca intermediate import-cert --name "int-vpn" --cert "/tmp/int-vpn.crt.pem"
```

### 7. OS Trust Store Import, Java Keystores & Active Directory Distribution

```bash
# Linux (auto-detects Debian/Ubuntu or RHEL/Fedora/Rocky/AlmaLinux; installs Root + active Intermediates)
sudo HOMECA_DIR="./ca-workspace" ./bin/homeca trust install-os

# Install only the Root CA or stage into a container/chroot rootfs
./bin/homeca trust install-os --distro debian --target-root /tmp/rootfs-staging --root-only --no-update

# Generate a standalone Java PKCS#12 truststore (Root CA + active Intermediate CAs)
./bin/homeca trust java-keystore --out ./homeca-truststore.p12 --storepass "changeit"

# Generate a Java PKCS#12 truststore merged with the host JVM's default cacerts
./bin/homeca trust java-keystore --out ./merged-cacerts.p12 --storepass "changeit" --merge-system-cacerts

# Generate a Java identity keystore containing a leaf certificate, private key, and full chain (0600 permissions)
./bin/homeca trust java-keystore --out ./grafana-keystore.p12 --ca "int-k8s" --leaf "grafana.home.arpa" --storepass "changeit"
```

```powershell
# Windows: Import Root CA (Cert:\LocalMachine\Root) and active Intermediate CAs (Cert:\LocalMachine\CA)
./bin/homeca.ps1 trust install-os --scope LocalMachine

# Windows Active Directory: Publish Root CA (RootCA) and active Intermediates (SubCA + NTAuthCA) to a Domain Controller
./bin/homeca.ps1 trust publish-ad --dc "dc01.corp.home.arpa" --ntauth
```

### 8. Web Application, Automation REST API, Mobile Onboarding & Docker Container

```bash
# Start the Web Dashboard, Automation API & Mobile Onboarding Server (default 127.0.0.1:8080)
export HOMECA_API_TOKEN="my-automation-token"
./bin/homeca serve --host 0.0.0.0 --port 8080

# Request/ensure a certificate idempotently via REST API (Ansible / Terraform / curl)
curl -s -X POST http://127.0.0.1:8080/api/v1/certs \
  -H "Authorization: Bearer my-automation-token" \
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

# Mobile Device Onboarding URLs (open on iOS/Android or scan QR code at /enroll):
# - Onboarding Page & QR Code: http://<host>:8080/enroll
# - Apple iOS/iPadOS/macOS Profile: http://<host>:8080/enroll/ios.mobileconfig
# - Android Root CA Certificate:    http://<host>:8080/enroll/android/root.crt

# Run in a Docker Container with $HOMECA_DIR mounted at /var/lib/homeca
HOMECA_DIR="./ca-workspace" HOMECA_API_TOKEN="my-automation-token" docker compose up -d
```

### 9. Interactive Terminal UI (TUI)

```bash
# Launch interactive TUI (uses gum when available, or native prompts with --no-gum)
./bin/homeca
./bin/homeca tui
./bin/homeca --no-gum tui
```

### 10. PowerShell Usage (Windows / Cross-Platform)

```powershell
./bin/homeca.ps1 root init --cn "HomeCA Root Authority" --no-encrypt
./bin/homeca.ps1 intermediate init --name "int-win" --cn "HomeCA Windows Intermediate" --no-encrypt
./bin/homeca.ps1 cert create --ca "int-win" --cn "iis.home.arpa" --san "DNS:iis.home.arpa" --full-chain --pkcs12
./bin/homeca.ps1 renew status --expiring-within 30
```

---

## Running Automated Tests

```bash
./tests/run-tests.sh
```
