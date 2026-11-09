# HomeCA — Certificate Authority & Lifecycle Management

HomeCA is a cross-platform scripting toolkit (`bash` and `powershell`) that eliminates the complexity of bootstrapping an OpenSSL Certificate Authority foundation, managing **parallel** and **series (chained)** Intermediate Signing CAs, issuing end-entity certificates with full-chain and PKCS#12 exports, and tracking certificate renewals and revocations.

## Key Features

- **Zero Manual Config Editing**: Automatically renders isolated, pre-configured `openssl.cnf` and X.509 v3 extension files for the Root CA, Intermediate CAs, and Leaf certificates.
- **Parallel & Series Intermediate CAs**:
  - **Parallel Intermediates**: Create multiple independent Intermediate CAs directly under the Root CA (e.g., `int-homelab`, `int-iot`, `int-vpn`) with `pathlen:0` by default.
  - **Series (Chained) Intermediates**: Create multi-tier subordinate Intermediate CAs (`--parent <upstream-slug>`) under a parent Intermediate CA configured with `--pathlen 1` (or higher).
- **Offline / Air-Gapped Root CA Support**: Supports both direct local signing and a two-step air-gapped CSR workflow (`--offline-csr` → `root sign-intermediate` → `intermediate import-cert`).
- **Single-Step Full-Chain & PKCS#12 Export**: Issue `server`, `client`, or `both` leaf certificates with DNS and IP Subject Alternative Names (SANs), and export ordered `fullchain.pem`, `fullchain-root.pem`, and `.p12`/`.pfx` bundles during creation or on demand.
- **Renewal Tracking & Single-Command Renewal**: Tracks all issued certificates in `$HOMECA_DIR/inventory.json`, flags expiring certificates (`ExpiringSoon`), and renews certificates in a single command without re-entering subject or SAN attributes (rotating private keys by default or preserving keys via `--reuse-key`).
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

### 4. Two-Step Air-Gapped Root CA Workflow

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

### 5. Interactive Terminal UI (TUI)

```bash
# Launch interactive TUI (uses gum when available, or native prompts with --no-gum)
./bin/homeca
./bin/homeca tui
./bin/homeca --no-gum tui
```

### 6. PowerShell Usage (Windows / Cross-Platform)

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
