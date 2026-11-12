# Feature Specification: OS Trust Store Import, Java Keystores & Active Directory Distribution

**Feature Branch**: `003-os-trust-keystore-distribution`

**Created**: 2026-11-11

**Status**: Draft

**Input**: User description: "**Problem**
Machines in my environment don't trust the certs
**Solution**
Add options to import the certs into the os. For linux (rhel and debian based), bash script should have an option for adding certs to os trust anchors. Bash script should also support creating java keystore consumable by java applications. For windows, powershell script should support importing into os cert store and support pushing cert to a domain controller for distribution via AD"

## Clarifications

### Session 2026-11-11

- Q: Which CA certificates should be imported into the OS trust store by default when no specific CA filter is passed? (FR-001) → A: Option A — Import the Root CA and all active Intermediate CAs by default (with `--root-only` and `--ca <slug>` flags to restrict).
- Q: How should the Java keystore generator create truststores and keystores by default? (FR-004) → A: Option A — Generate a standalone PKCS#12 (`.p12`) file by default, with optional `--format jks` and `--merge-system-cacerts` flags.
- Q: How should the PowerShell toolkit push CA certificates to an Active Directory Domain Controller for domain-wide distribution? (FR-007) → A: Option A — Publish Root CA to `RootCA` and Intermediate CAs to `SubCA` (and optional `NTAuthCA`) using `certutil -dspublish`, supporting both remote `--dc <hostname>` execution via PowerShell Remoting and local domain execution.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Install CA Trust Anchors into Linux OS Trust Stores (Priority: P1)

A homelab or enterprise system administrator running Linux hosts (both Debian/Ubuntu-family and RHEL/Fedora/Rocky/AlmaLinux-family distributions) needs browsers, CLI tools, and system services on those machines to automatically trust certificates signed by the HomeCA hierarchy. The administrator runs a single command (or interactive menu option) to install the Root CA (and optionally active Intermediate Signing CAs) into the host's native OS trust anchor store and refresh the system-wide trust bundle.

**Why this priority**: Without OS-level trust anchor installation on Linux hosts, standard system utilities, container runtimes, and HTTP clients reject all certificates issued by the private CA.

**Independent Test**: Initialize a Root CA and Intermediate CA, issue a server certificate, execute the Linux OS trust anchor import command targeting either a simulated or live Debian-style (`/usr/local/share/ca-certificates`) and RHEL-style (`/etc/pki/ca-trust/source/anchors`) trust directory, and verify that the CA certificates are installed with `0644` permissions, the system trust update mechanism is invoked, and certificate verification succeeds against the resulting trust bundle.

**Acceptance Scenarios**:

1. **Given** an initialized Root CA (and optional Intermediate CA) on a Debian/Ubuntu-based Linux system, **When** the administrator runs the OS trust import command, **Then** the CA certificate(s) are copied into the Debian trust anchor directory with a `.crt` extension (`0644` permissions) and the system trust store rebuild command is executed so system tools trust certificates chained to the CA.
2. **Given** an initialized Root CA (and optional Intermediate CA) on a RHEL/Fedora/Rocky/AlmaLinux-based system, **When** the administrator runs the OS trust anchor import command, **Then** the CA certificate(s) are copied into the RHEL trust anchor directory (`0644` permissions) and the system trust extraction command is executed.
3. **Given** an administrator who wants to preview or stage trust installation without root privileges or on a custom target root filesystem, **When** they specify a custom target root directory or dry-run/staging mode, **Then** the tool validates and places the trust anchor files in the target path (or outputs the exact commands) without failing due to missing superuser privileges.

---

### User Story 2 - Generate Java Keystores and Truststores Consumable by Java Applications (Priority: P1)

A system administrator or developer running JVM-based applications (such as Spring Boot, Jenkins, Kafka, Elasticsearch, Keycloak, or Tomcat) notices that Java applications ignore the OS trust store by default and reject HomeCA certificates unless they are present in a Java Keystore/Truststore. The administrator uses a single command (or interactive menu option) to generate a Java-consumable truststore (containing the Root CA and optional Intermediate CAs) and/or a Java identity keystore (containing an issued leaf certificate, its private key, and full certificate chain) ready for JVM consumption.

**Why this priority**: JVM applications maintain an independent trust store (`cacerts` / PKCS#12 / JKS); providing built-in Java truststore and keystore creation eliminates arcane `keytool` / `openssl` conversion errors.

**Independent Test**: Generate a Java truststore from the workspace CAs and a Java keystore for an issued leaf certificate, then verify that standard keystore inspection tools can read the entries, aliases, and certificate chains using the configured store password.

**Acceptance Scenarios**:

1. **Given** an initialized Root CA and Intermediate CA, **When** the administrator requests a Java truststore export with a specified output file and password (defaulting to the standard Java truststore password `changeit` when unspecified), **Then** the tool produces a valid Java truststore file containing trusted CA certificate entries with human-readable aliases (`homeca-root`, `homeca-<intermediate-slug>`).
2. **Given** an issued leaf certificate and private key, **When** the administrator requests a Java keystore (or exports a keystore during/after certificate creation), **Then** the tool generates a Java-consumable keystore containing the private key, leaf certificate, and full upstream certificate chain under a deterministic alias with `0600` file permissions.
3. **Given** a Linux host where the Java `keytool` binary is not installed, **When** the administrator generates a Java truststore or keystore, **Then** the tool either produces a standards-compliant PKCS#12 (`.p12` / `.pfx`) keystore (natively supported as the default keystore format by Java 9+) using OpenSSL or clearly reports if legacy `.jks` format requires `keytool`.

---

### User Story 3 - Import CA Certificates into Windows Certificate Store & Distribute via Active Directory Domain Controller (Priority: P2)

A Windows system administrator needs Windows workstations and servers to trust HomeCA certificates. For standalone Windows machines, the administrator runs a command in the PowerShell toolkit to import the Root CA into the Windows Trusted Root Certification Authorities store and Intermediate CAs into the Intermediate Certification Authorities store. For Active Directory domain environments, the administrator runs a command to publish/push the Root CA and Intermediate CA certificates to a Domain Controller so Active Directory automatically distributes trust across all domain-joined machines.

**Why this priority**: Windows environments rely on the Windows Certificate Store (`Cert:\LocalMachine\Root` and `Cert:\LocalMachine\CA`) and Active Directory Enterprise PKI containers (`RootCA`, `SubCA`, `NTAuth`) for fleet-wide certificate trust.

**Independent Test**: Run the PowerShell trust import and Active Directory distribution commands in a test harness (using injectable/mockable store and Domain Controller publishing handlers for cross-platform automated verification), confirming that Root and Intermediate CA certificates are routed to the correct store locations (`Root` vs `CA`) and that Domain Controller publishing targets the proper Active Directory containers (`RootCA` and `SubCA`) with full audit logging.

**Acceptance Scenarios**:

1. **Given** an initialized Root CA and Intermediate CA on a Windows host, **When** the administrator executes the Windows OS certificate store import command, **Then** the Root CA certificate is imported into the Trusted Root Certification Authorities store (`LocalMachine\Root` by default, or `CurrentUser\Root` when user-scoped) and the Intermediate CA certificate is imported into the Intermediate Certification Authorities store (`LocalMachine\CA` or `CurrentUser\CA`).
2. **Given** an Active Directory domain environment and a target Domain Controller (or current domain context), **When** the administrator runs the Active Directory push/publish command for the Root CA and/or Intermediate CA, **Then** the tool publishes the Root CA to the Active Directory `RootCA` container and the Intermediate CA to the `SubCA` container (and optionally `NTAuthCA` when requested for smart card/client authentication) on the specified Domain Controller.
3. **Given** a Windows host without Administrator elevation or without connectivity/permissions to the specified Domain Controller, **When** the administrator attempts machine-wide import or AD publishing, **Then** the tool exits with a non-zero status code and outputs a clear, actionable error message explaining the required privilege or Domain Controller connectivity prerequisite.

---

### Edge Cases

- **Duplicate Trust Anchor Import (Idempotency)**: What happens when the Root CA or Intermediate CA is already present in the Linux trust anchor directory, Java truststore, Windows Certificate Store, or Active Directory? The operation MUST be idempotent—updating or skipping the existing identical certificate cleanly without creating duplicate conflicting aliases or failing.
- **Unsupported Linux Distribution Detection**: What happens when the Linux OS trust import is run on a distribution that uses neither Debian `update-ca-certificates` nor RHEL `update-ca-trust`? The tool MUST detect the missing OS trust utility, exit with a clear diagnostic error code, and state the supported trust anchor directories or allow `--target-root` and `--distro` overrides.
- **Privilege Requirements on Linux & Windows**: Adding system-wide OS trust anchors requires root/Administrator privileges. When run by an unprivileged user without a custom `--target-root` / `--scope CurrentUser`, the tool MUST fail fast with a clear privilege error rather than leaving partial files behind.
- **Java Keystore Password Constraints**: Java `keytool` and JVM truststores require passwords to be at least 6 characters long (conventionally `changeit` for truststores). If a password shorter than 6 characters is supplied for a Java keystore/truststore, the tool MUST reject it with an argument validation error (exit code `2`).
- **Offline or Unreachable Domain Controller**: When pushing certificates to a specified Domain Controller (`--dc <hostname>`), if the Domain Controller is unreachable or rejects the publish operation, the tool MUST report the failure, log the failed attempt in `audit.jsonl`, and exit with an operational error code.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The Bash toolkit MUST provide a command and interactive TUI workflow to install the Root CA certificate and all active Intermediate CA certificates by default into the local Linux OS trust anchor store (with `--root-only` and `--ca <slug>` flags to restrict which CA certificates are imported).
- **FR-002**: The Linux OS trust anchor installer MUST auto-detect and support both **Debian/Ubuntu-based** distributions (installing `.crt` files into `/usr/local/share/ca-certificates/` and running `update-ca-certificates`) and **RHEL/Fedora/CentOS/Rocky/AlmaLinux-based** distributions (installing `.crt` / `.pem` files into `/etc/pki/ca-trust/source/anchors/` and running `update-ca-trust extract`).
- **FR-003**: The Linux OS trust anchor installer MUST support a target filesystem root override (`--target-root <path>`) and distro family override (`--distro <auto|debian|rhel>`) so administrators can populate container rootfses, chroots, or test environments without modifying the host OS.
- **FR-004**: The Bash toolkit MUST provide a command and interactive TUI workflow to create a standalone Java-consumable keystore/truststore file containing the Root CA and active Intermediate CA trust anchors (truststore mode) and/or an issued leaf certificate's private key and full chain (identity keystore mode), with an optional `--merge-system-cacerts` flag to clone and merge the host JVM's default `cacerts` bundle into the output truststore.
- **FR-005**: Java keystore/truststore generation MUST default to the modern PKCS#12 (`.p12`) format (with `--format jks` supported when `keytool` is installed), validate that the store password is at least 6 characters (defaulting to `changeit` for truststores when not specified), and enforce `0600` permissions whenever a private key or custom password is included.
- **FR-006**: The PowerShell toolkit MUST provide a command and interactive TUI workflow to import the Root CA certificate into the Windows Trusted Root Certification Authorities store (`Root`) and all active Intermediate CA certificates into the Windows Intermediate Certification Authorities store (`CA`) by default (with `--root-only` and `--ca <slug>` flags to restrict scope), supporting both `LocalMachine` (default) and `CurrentUser` store scopes.
- **FR-007**: The PowerShell toolkit MUST provide a command and interactive TUI workflow to push/publish CA certificates to an Active Directory Domain Controller for domain-wide Group Policy / AD trust distribution—publishing the Root CA to `RootCA` and Intermediate CAs to `SubCA` (plus `NTAuthCA` when `--ntauth` is requested) via `certutil -dspublish`, supporting both remote Domain Controller execution via PowerShell Remoting (`--dc <hostname>`) and direct local domain execution.
- **FR-008**: Every OS trust import, Java keystore/truststore creation, and Active Directory Domain Controller publish operation MUST record a structured audit event in `$HOMECA_DIR/audit.jsonl` capturing the action, target store/DC, certificate serial/subject, and outcome.

### Key Entities

- **OS Trust Anchor Target**: Represents the operating system trust repository being updated, including platform family (`debian`, `rhel`, `windows-store`), scope (`system` / `LocalMachine` vs `user` / `CurrentUser`), anchor file path or store path (`Cert:\LocalMachine\Root`, `Cert:\LocalMachine\CA`), and refresh utility status.
- **Java Keystore / Truststore Artifact**: A Java-consumable cryptographic store file (`.p12` PKCS#12 or `.jks` JKS) containing either trusted CA certificate entries (`trustedCertEntry` aliases) or a private key entry (`PrivateKeyEntry` with full certificate chain), protected by a >= 6-character store password.
- **Active Directory PKI Publish Target**: Represents an Active Directory Domain Controller and Enterprise PKI configuration container (`RootCA`, `SubCA`, `NTAuthCA`) receiving a published CA certificate for domain-wide distribution.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Administrators can install HomeCA Root and Intermediate certificates into Debian-family or RHEL-family Linux OS trust stores in a single command (under 15 seconds), resulting in immediate certificate chain trust by system TLS clients.
- **SC-002**: 100% of generated Java truststores and identity keystores can be loaded by standard Java runtime utilities (`keytool -list` or JVM `SSLContext`) on the first attempt without manual format conversion or alias conflicts.
- **SC-003**: Administrators on Windows can import Root and Intermediate CA certificates into the appropriate Windows Certificate Stores (`Root` and `CA`) or publish them to an Active Directory Domain Controller in a single command, with 100% of operations recorded in the workspace audit log.
- **SC-004**: 100% of repeat trust import or keystore generation executions are idempotent, updating existing entries cleanly without creating duplicate trust anchors or failing on pre-existing certificates.

## Assumptions

- On Linux, system-wide OS trust anchor installation requires root privileges (`EUID == 0` or `sudo`) when writing to `/usr/local/share/ca-certificates` or `/etc/pki/ca-trust/source/anchors`, whereas `--target-root <dir>` can be run by any user with write access to `<dir>`.
- Java 9 and all modern LTS releases (Java 11, 17, 21+) use PKCS#12 as the native default keystore and truststore format (`javax.net.ssl.trustStoreType=PKCS12` / auto-detected by file header), and Java `keytool` will be used automatically when present on `PATH` (for both `.jks` and `.p12` `trustedCertEntry` generation) with an OpenSSL PKCS#12 fallback when `keytool` is absent.
- On Windows, pushing certificates to a Domain Controller for Active Directory distribution uses Windows built-in Enterprise PKI publishing (`certutil.exe -dspublish` and/or PowerShell remoting `Invoke-Command -ComputerName <dc>`) and requires Domain Admin / Enterprise Admin permissions on the domain.
