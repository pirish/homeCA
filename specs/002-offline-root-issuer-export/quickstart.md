# Quickstart & Validation Guide: Offline Root CA Storage & Intermediate Issuer Export

**Feature**: `002-offline-root-issuer-export`  
**Date**: 2026-11-10

## References

- CLI & TUI Contract: [`contracts/cli-contract.md`](./contracts/cli-contract.md)
- Data Model & Manifest Schema: [`data-model.md`](./data-model.md)

---

## Scenario 1: Export Intermediate CA Bundle & Kubernetes `cert-manager` Manifest (US1 & US2)

```bash
export HOMECA_DIR="/tmp/homeca-002-demo"

# 1. Initialize Root CA, parent Intermediate CA, and subordinate series Intermediate CA
./bin/homeca --non-interactive root init --cn "HomeCA Root Authority" --no-encrypt
./bin/homeca --non-interactive intermediate init --name "int-cloud" --cn "HomeCA Cloud Primary CA" --pathlen 1 --no-encrypt
./bin/homeca --non-interactive intermediate init --name "int-k8s-prod" --cn "HomeCA K8s Prod Issuer" --parent "int-cloud" --pathlen 0 --no-encrypt

# 2. Export subordinate Intermediate CA bundle + cert-manager ClusterIssuer manifest
./bin/homeca --non-interactive intermediate export \
  --name "int-k8s-prod" \
  --out-dir "/tmp/k8s-issuer-export" \
  --cert-manager \
  --issuer-kind "ClusterIssuer" \
  --issuer-name "homeca-cluster-issuer" \
  --secret-name "homeca-ca-secret" \
  --namespace "cert-manager"
```

**Expected Verification**:
```bash
# Verify exported files & 0600 permissions on private key and manifest
ls -la /tmp/k8s-issuer-export/
# Verify fullchain.pem contains 3 certificates (int-k8s-prod + int-cloud + Root CA)
grep -c "BEGIN CERTIFICATE" /tmp/k8s-issuer-export/fullchain.pem
# Verify decoded tls.crt from cert-manager-issuer.yaml matches fullchain.pem
```

---

## Scenario 2: Offload Root CA to Removable Storage & Sign Intermediate Directly from Offline Media (US3)

```bash
# 1. Offload Root CA private key and portable state to external mount path
./bin/homeca --non-interactive root offload --to "/tmp/usb-offline-root"

# Verify local private key is removed from active workspace
test ! -f "$HOMECA_DIR/root/private/ca.key.pem" && echo "Local Root key safely removed"

# 2. Create a new Intermediate CA by referencing the mounted offline Root CA path
./bin/homeca --non-interactive intermediate init \
  --name "int-dmz" \
  --cn "HomeCA DMZ Signing CA" \
  --offline-key "/tmp/usb-offline-root" \
  --no-encrypt

# Verify local workspace still has NO Root CA private key after signing
test ! -f "$HOMECA_DIR/root/private/ca.key.pem" && echo "Workspace remains clean of Root private key"
```

---

## Scenario 3: Smart Card / YubiKey Readiness Check & Hardware Token Operations (US3)

```bash
# 1. Check host readiness for YubiKey / Smart Card support
./bin/homeca root hardware-check --provider auto || true

# 2. Import or initialize Root CA on hardware token (when yubico-piv-tool / pkcs11-tool available)
./bin/homeca root import-to-hardware --provider yubikey --slot 9c --offline-key "/tmp/usb-offline-root"

# 3. Run full automated test suite (includes simulated hardware token provider tests)
./tests/run-tests.sh
```
