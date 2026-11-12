# CLI & Interactive TUI Contract: OS Trust Store Import, Java Keystores & Active Directory Distribution

**Feature**: `003-os-trust-keystore-distribution`  
**Date**: 2026-11-11

## 1. Trust & Keystore Command Group (`homeca trust`)

### 1.1 `homeca trust install-os` (Linux Bash & Windows PowerShell)
Install the Root CA and all active Intermediate Signing CAs (by default) into the operating system trust store (`FR-001`–`FR-003`, `FR-006`).
- `--root-only` *(optional, default: `false`)*: Install only the Root CA certificate (`root/certs/ca.crt.pem`).
- `--ca <slug>` *(optional)*: Install only a specific Intermediate CA (or `root`).
- **Linux-specific flags (`bin/homeca`)**:
  - `--distro <auto|debian|rhel>` *(optional, default: `auto`)*: Target Linux distribution family (`debian` uses `<target-root>/usr/local/share/ca-certificates/*.crt` + `update-ca-certificates`; `rhel` uses `<target-root>/etc/pki/ca-trust/source/anchors/*.crt` + `update-ca-trust extract`).
  - `--target-root <path>` *(optional, default: `/`)*: Filesystem root prefix (allows staging into a container rootfs or unprivileged test directory).
  - `--prefix <prefix>` *(optional, default: `homeca`)*: Filename prefix for installed anchor `.crt` files.
  - `--no-update` *(optional)*: Copy anchor `.crt` files without invoking the OS trust rebuild binary.
- **Windows-specific flags (`bin/homeca.ps1`)**:
  - `--scope <LocalMachine|CurrentUser>` *(optional, default: `LocalMachine`)*: Windows Certificate Store location (`Cert:\<Scope>\Root` for Root CA and `Cert:\<Scope>\CA` for Intermediate CAs).

### 1.2 `homeca trust java-keystore` (Bash & PowerShell)
Generate a Java-consumable truststore (containing CA trust anchors) or identity keystore (containing an issued leaf certificate, private key, and full chain) (`FR-004`, `FR-005`).
- `--out <file>` *(required)*: Path to the output keystore file (`.p12` or `.jks`).
- `--format <pkcs12|jks>` *(optional, default: `pkcs12`)*: Keystore format (`pkcs12` works with either `keytool` or OpenSSL 3.2 `-jdktrust`; `jks` requires Java `keytool`).
- `--storepass <password>` *(optional, default: `changeit`)*: Keystore password. MUST be at least 6 characters long (exits with code `2` if `< 6` characters).
- `--root-only` *(optional)*: Include only the Root CA in the generated truststore.
- `--ca <slug>` *(optional)*: Restrict truststore to a specific CA, or specify the issuing Intermediate CA when `--leaf <cert-slug>` is used.
- `--leaf <cert-slug>` *(optional)*: Generate a Java identity keystore containing the specified leaf certificate's private key and full certificate chain (`root-chain.pem`).
- `--alias <alias>` *(optional)*: Custom alias for single-CA or `--leaf` entry (defaults to `homeca-root`, `homeca-<int-slug>`, and `<leaf-slug>`).
- `--merge-system-cacerts` *(optional)*: Copy and merge the host JVM's default `cacerts` bundle into `--out` before adding HomeCA trust anchors.
- `--force` *(optional)*: Overwrite `--out` if it already exists.

### 1.3 `homeca trust publish-ad` (Windows PowerShell & Cross-Platform CLI)
Push/publish Root CA and Intermediate CA certificates to an Active Directory Domain Controller for domain-wide distribution (`FR-007`).
- `--dc <hostname>` *(optional)*: Target Domain Controller hostname or FQDN (executes remotely via PowerShell Remoting `Invoke-Command -ComputerName <dc>` or passes the DC target to the AD publish handler; when omitted, publishes to the current Active Directory domain context).
- `--root-only` *(optional)*: Publish only the Root CA certificate to the `RootCA` container.
- `--ca <slug>` *(optional)*: Publish only the specified Intermediate CA certificate to the `SubCA` container.
- `--ntauth` *(optional)*: Also publish Intermediate CA certificate(s) to the `NTAuthCA` enterprise container.

---

## 2. Interactive TUI Extensions (`homeca tui`)

The interactive TUI menu (`lib/bash/ui.sh` and `lib/ps1/Ui.ps1`) is expanded with:
- **Install CA Trust into OS / Generate Java Keystore / Publish to AD**:
  - **Linux (`lib/bash/ui.sh`)**: Prompts to either (1) Install CA trust anchors into the Linux OS trust store (`debian` / `rhel` / `auto`) or (2) Generate a Java Keystore / Truststore (`.p12` / `.jks`).
  - **Windows (`lib/ps1/Ui.ps1`)**: Prompts to (1) Import CA certificates into Windows Certificate Store (`LocalMachine` / `CurrentUser`), (2) Push CA certificates to an Active Directory Domain Controller (`RootCA` / `SubCA` / `NTAuthCA`), or (3) Generate a Java Keystore / Truststore.

---

## 3. Exit Codes

| Exit Code | Meaning |
|-----------|---------|
| `0` | Success |
| `1` | Operational, cryptographic, or Domain Controller / `keytool` execution error |
| `2` | Invalid arguments (e.g., `--storepass` shorter than 6 characters, unknown CA, unsupported `--distro` or `--format`) |
| `3` | Resource conflict (target keystore file `--out` exists without `--force`) |
| `4` | Offline Root CA private key missing |
| `5` | Hardware token libraries/tools unavailable |
| `6` | Insufficient OS privileges (e.g., writing to system trust anchors without root/Administrator elevation) or unsupported OS trust utility |
