# Quickstart & Validation Guide: OS Trust Store Import, Java Keystores & Active Directory Distribution

**Feature**: `003-os-trust-keystore-distribution`  
**Date**: 2026-11-11

## References

- CLI & TUI Contract: [`contracts/cli-contract.md`](./contracts/cli-contract.md)
- Data Model & Schemas: [`data-model.md`](./data-model.md)

---

## Scenario 1: Install Root & Intermediate CA Trust Anchors on Linux (Debian & RHEL) (US1)

```bash
export HOMECA_DIR="/tmp/homeca-003-demo"

# 1. Initialize Root CA and Intermediate Signing CA
./bin/homeca --non-interactive root init --cn "HomeCA Root Authority" --no-encrypt
./bin/homeca --non-interactive intermediate init --name "int-infra" --cn "HomeCA Infra Intermediate" --no-encrypt

# 2. Install CA trust anchors into a Debian/Ubuntu rootfs (or host "/" with sudo)
./bin/homeca --non-interactive trust install-os --distro debian --target-root "/tmp/debian-rootfs" --no-update

# 3. Install CA trust anchors into a RHEL/Rocky/AlmaLinux rootfs (or host "/" with sudo)
./bin/homeca --non-interactive trust install-os --distro rhel --target-root "/tmp/rhel-rootfs" --no-update
```

**Expected Verification**:
```bash
# Verify Debian anchor files (.crt, 0644)
ls -la /tmp/debian-rootfs/usr/local/share/ca-certificates/
# Verify RHEL anchor files (.crt, 0644)
ls -la /tmp/rhel-rootfs/etc/pki/ca-trust/source/anchors/
```

---

## Scenario 2: Generate Java Truststore & Leaf Identity Keystore (US2)

```bash
# 1. Generate a standalone Java PKCS#12 truststore (default password 'changeit')
./bin/homeca --non-interactive trust java-keystore \
  --out "/tmp/homeca-truststore.p12" \
  --storepass "changeit"

# 2. Issue a leaf certificate for a Java service and generate a Java identity keystore
./bin/homeca --non-interactive cert create \
  --ca "int-infra" \
  --name "keycloak.home.arpa" \
  --cn "keycloak.home.arpa" \
  --san "DNS:keycloak.home.arpa"

./bin/homeca --non-interactive trust java-keystore \
  --out "/tmp/keycloak-keystore.p12" \
  --ca "int-infra" \
  --leaf "keycloak.home.arpa" \
  --storepass "keycloak-secret"
```

---

## Scenario 3: Windows OS Certificate Store Import & Active Directory Domain Controller Push (US3)

```powershell
# 1. Import Root CA (to LocalMachine\Root) and Active Intermediates (to LocalMachine\CA)
./bin/homeca.ps1 --non-interactive trust install-os --scope LocalMachine

# 2. Push Root CA (RootCA) and Intermediate CAs (SubCA + NTAuthCA) to a Domain Controller
./bin/homeca.ps1 --non-interactive trust publish-ad --dc "dc01.home.arpa" --ntauth
```
