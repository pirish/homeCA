# Phase 0 Research: OS Trust Store Import, Java Keystores & Active Directory Distribution

**Feature**: `003-os-trust-keystore-distribution`  
**Date**: 2026-11-11

## 1. Linux OS Trust Anchor Installation (Debian & RHEL Families)

- **Decision**: Introduce `homeca trust install-os` in `lib/bash/trust.sh` supporting automatic and explicit Linux distribution family detection (`--distro <auto|debian|rhel>`) and target root filesystem override (`--target-root <path>`):
  - **Debian / Ubuntu / Mint / Kali (`debian`)**:
    - Anchor directory: `<target-root>/usr/local/share/ca-certificates/`
    - File naming requirement: MUST end in `.crt` (`homeca-root.crt`, `homeca-<int-slug>.crt`) with `0644` permissions (`update-ca-certificates` ignores `.pem` extensions).
    - System refresh command: `update-ca-certificates` (overridable via `HOMECA_UPDATE_CA_BIN` for testing).
  - **RHEL / Fedora / CentOS / Rocky / AlmaLinux (`rhel`)**:
    - Anchor directory: `<target-root>/etc/pki/ca-trust/source/anchors/`
    - File naming requirement: `homeca-root.crt` and `homeca-<int-slug>.crt` with `0644` permissions.
    - System refresh command: `update-ca-trust extract` (overridable via `HOMECA_UPDATE_CA_BIN` for testing).
  - **Auto-Detection Order (`--distro auto`)**:
    1. Inspect `<target-root>/etc/os-release` (`ID` / `ID_LIKE` matching `debian|ubuntu` vs `rhel|fedora|centos|rocky|almalinux`) when present.
    2. Fallback to checking anchor directory / binary existence (`update-ca-certificates` vs `update-ca-trust`).
  - **Default CA Selection**: Installs the Root CA and all `Active` Intermediate CAs by default (`FR-001`), with `--root-only` and `--ca <slug>` flags to restrict scope.
- **Rationale**: Using `.crt` extension with `0644` permissions satisfies both `update-ca-certificates` (Debian) and `update-ca-trust extract` (RHEL). Supporting `--target-root <dir>` enables unprivileged staging, container rootfs injection, and 100% deterministic automated testing of both Debian and RHEL layouts on any Linux machine.
- **Alternatives Considered**:
  - *Appending directly to `/etc/ssl/certs/ca-certificates.crt`*: Rejected because OS package upgrades overwrite the compiled bundle whenever `update-ca-certificates` or `update-ca-trust` runs.

## 2. Java Keystore & Truststore Creation (`.p12` PKCS#12 & `.jks` JKS)

- **Decision**: Introduce `homeca trust java-keystore` in `lib/bash/trust.sh` (and `New-HomeCaJavaKeystore` in `lib/ps1/Trust.ps1`) supporting both **CA Truststore mode** (default: Root CA + all active Intermediate CAs) and **Leaf Identity Keystore mode** (`--leaf <cert-slug> --ca <int-slug>`):
  - **Default Format**: `pkcs12` (`.p12`), the standard default keystore format in Java 9, 11, 17, and 21+.
  - **Dual Backend (`keytool` + OpenSSL 3.2 `-jdktrust`)**:
    - When `keytool` (or `HOMECA_KEYTOOL_BIN`) is available on `PATH`: uses `keytool -importcert -noprompt -trustcacerts` to populate `trustedCertEntry` records with deterministic aliases (`homeca-root`, `homeca-<int-slug>`) in either `PKCS12` or `JKS` format.
    - When `keytool` is not installed on the host and `--format pkcs12` is used: uses OpenSSL (`openssl pkcs12 -export -nokeys -jdktrust anyExtendedKeyUsage` on OpenSSL 3.2+, or standard `openssl pkcs12 -export -nokeys`) so Java truststores can be generated with zero JDK dependencies on minimal hosts.
    - When `--format jks` is requested without `keytool` installed: fails fast with a clear diagnostic explaining that legacy `.jks` format requires `keytool` (`openjdk-headless`), or use `--format pkcs12`.
  - **System `cacerts` Merging (`--merge-system-cacerts`)**: Copies the host JVM's default `cacerts` store (from `HOMECA_SYSTEM_CACERTS`, `$JAVA_HOME/lib/security/cacerts`, `/etc/pki/java/cacerts`, or `/etc/ssl/certs/java/cacerts`) to the `--out` path first before adding HomeCA trust anchors.
  - **Password Validation & Permissions**: Enforces Java's `>= 6`-character password requirement (exit code `2` if `< 6` chars; defaults to `changeit` in truststore mode). Enforces `0600` permissions when `--leaf` private keys or custom passwords are used.
- **Rationale**: Satisfies `FR-004`, `FR-005`, and `SC-002` while maintaining Constitution Principle I (minimal runtime dependencies) by working out-of-the-box with OpenSSL 3.2 `-jdktrust` even when a JDK is not installed on the CA host.
- **Alternatives Considered**:
  - *Modifying `/etc/pki/java/cacerts` in-place by default*: Rejected during clarification because applications frequently need a portable truststore file and in-place mutation risks breaking system-wide JVM upgrades.

## 3. Windows OS Certificate Store Import & Active Directory Domain Controller Distribution

- **Decision**: Introduce `lib/ps1/Trust.ps1` (`Install-HomeCaWindowsTrust` and `Publish-HomeCaActiveDirectory`) and corresponding CLI wiring (`trust install-os` and `trust publish-ad`):
  - **Windows OS Certificate Store (`Install-HomeCaWindowsTrust`)**:
    - Imports the Root CA into `Cert:\<Scope>\Root` (Trusted Root Certification Authorities) and all active Intermediate CAs into `Cert:\<Scope>\CA` (Intermediate Certification Authorities), where `<Scope>` defaults to `LocalMachine` (or `CurrentUser` via `--scope CurrentUser`).
    - Idempotently checks certificate SHA-1 thumbprint before importing so repeat executions succeed cleanly (`SC-004`).
  - **Active Directory Domain Controller Distribution (`Publish-HomeCaActiveDirectory`)**:
    - Publishes the Root CA to the Active Directory `RootCA` container (`certutil.exe -dspublish -f <ca.crt.pem> RootCA`) and active Intermediate CAs to the `SubCA` container (`certutil.exe -dspublish -f <intermediate.crt.pem> SubCA`), plus `NTAuthCA` when `--ntauth` is passed.
    - When `--dc <hostname>` is specified: transfers the certificate payload over PowerShell Remoting (`Invoke-Command -ComputerName <dc>`) or passes the DC target to the configurable AD publish handler (`HOMECA_AD_PUBLISH_CMD`) so certificates are published directly on the Domain Controller (`FR-007`).
- **Rationale**: `Cert:\LocalMachine\Root` + `Cert:\LocalMachine\CA` and `certutil -dspublish` (`RootCA` / `SubCA` / `NTAuthCA`) are the native Windows and Active Directory Enterprise PKI mechanisms that Group Policy auto-enrollment clients consume automatically.
- **Alternatives Considered**:
  - *Manual Registry `.reg` file export*: Rejected because `.reg` imports do not trigger Active Directory Enterprise PKI container propagation across domain-joined machines.
