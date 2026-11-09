# Quickstart & Validation Guide: HomeCA

**Feature**: `001-ca-lifecycle-management`  
**Date**: 2026-11-08

## Prerequisites

- **OpenSSL**: v1.1.1+ or v3.x (`openssl version`)
- **Shell Environment**:
  - **Linux / macOS / WSL**: Bash 4.4+ (`bash --version`), `jq` (recommended), `gum` (optional, for enhanced TUI styling)
  - **Windows / Cross-Platform**: Windows PowerShell 5.1+ or PowerShell 7+ (`pwsh`)
- **References**:
  - CLI & TUI Contract: [`contracts/cli-contract.md`](./contracts/cli-contract.md)
  - Workspace Data Model: [`data-model.md`](./data-model.md)

---

## Scenario 1: Bootstrap Root CA and Parallel + Series Intermediate CAs (US1)

### 1.1 Initialize the Root CA
```bash
export HOMECA_DIR="/tmp/homeca-demo"
./bin/homeca --non-interactive root init \
  --cn "HomeCA Root Authority" \
  --org "HomeLab PKI" \
  --country "US" \
  --no-encrypt
```

### 1.2 Create Parallel Intermediate CAs (`int-services` and `int-iot`)
```bash
# Standard leaf-signing intermediate (pathlen:0 by default)
./bin/homeca --non-interactive intermediate init \
  --name "int-iot" \
  --cn "HomeCA IoT Signing CA" \
  --parent "root" \
  --no-encrypt

# Series-capable parent intermediate (pathlen:1 so it can sign a subordinate intermediate)
./bin/homeca --non-interactive intermediate init \
  --name "int-services" \
  --cn "HomeCA Services Primary CA" \
  --parent "root" \
  --pathlen 1 \
  --no-encrypt
```

### 1.3 Create a Series (Chained) Subordinate Intermediate CA (`int-k8s` under `int-services`)
```bash
./bin/homeca --non-interactive intermediate init \
  --name "int-k8s" \
  --cn "HomeCA Kubernetes Cluster CA" \
  --parent "int-services" \
  --pathlen 0 \
  --no-encrypt
```

**Expected Verification**:
```bash
openssl verify -CAfile "$HOMECA_DIR/root/certs/ca.crt.pem" \
  -untrusted "$HOMECA_DIR/intermediates/int-services/certs/intermediate.crt.pem" \
  "$HOMECA_DIR/intermediates/int-k8s/certs/intermediate.crt.pem"
# Expected output: .../intermediate.crt.pem: OK
```

---

## Scenario 2: Two-Step Air-Gapped Root CA Workflow (US1 / FR-004)

```bash
# Step 1 (Active Host): Create intermediate CSR without needing Root CA private key
./bin/homeca --non-interactive intermediate init \
  --name "int-vpn" \
  --cn "HomeCA VPN Signing CA" \
  --offline-csr \
  --no-encrypt

# Step 2 (Offline Root Host): Sign the CSR using Root CA
./bin/homeca --non-interactive root sign-intermediate \
  --csr "$HOMECA_DIR/intermediates/int-vpn/csr/intermediate.csr.pem" \
  --out "/tmp/int-vpn.signed.crt.pem" \
  --pathlen 0

# Step 3 (Active Host): Import signed certificate and activate Intermediate CA
./bin/homeca --non-interactive intermediate import-cert \
  --name "int-vpn" \
  --cert "/tmp/int-vpn.signed.crt.pem"
```

---

## Scenario 3: Issue Leaf Certificate with SANs, Full-Chain & PKCS#12 Export (US2)

```bash
./bin/homeca --non-interactive cert create \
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

**Expected Verification**:
```bash
openssl verify -CAfile "$HOMECA_DIR/root/certs/ca.crt.pem" \
  -untrusted "$HOMECA_DIR/intermediates/int-k8s/certs/chain.pem" \
  "$HOMECA_DIR/intermediates/int-k8s/issued/grafana.home.arpa/certs/grafana.home.arpa.crt.pem"
# Expected output: .../grafana.home.arpa.crt.pem: OK
```

---

## Scenario 4: Track Expirations, Renew Certificates, and Revoke (US3)

```bash
# Inspect certificate inventory and renewal status across all Intermediate CAs
./bin/homeca renew status --expiring-within 30

# Renew an existing certificate (rotates key by default, preserves SANs & profile, keeps old cert active)
./bin/homeca --non-interactive cert renew \
  --ca "int-k8s" \
  --name "grafana.home.arpa" \
  --full-chain

# Revoke a certificate and update the Intermediate CA CRL
./bin/homeca --non-interactive cert revoke \
  --ca "int-k8s" \
  --name "grafana.home.arpa" \
  --reason "superseded"
```

---

## Scenario 5: Interactive TUI Mode & Automated Test Suite (US4)

```bash
# Launch interactive TUI (uses gum if available, or native menu fallback with --no-gum)
./bin/homeca tui
./bin/homeca --no-gum tui

# Run the complete automated verification suite
./tests/run-tests.sh
```
