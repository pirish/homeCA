# Feature Specification: HomeCA Certificate Authority & Lifecycle Management

**Feature Branch**: `001-ca-lifecycle-management`

**Created**: 2026-11-08

**Status**: Draft

**Input**: User description: "**problem**
Setting up the foundation, creating certs, and managing cert lifecycle can be combersome and complicated.
**Solution**
HomeCA is a collection of scripts in bash (powershell should also be supported) that will generate the required configurations for openssl and root CA.  Functions will also be available to handle creating intermediate signing certs, creating certificates with the option of exporting the full chain, manage multiple series or parallel intermediate certs, and handle tracking of renewals.  A script running with commands and flags is the minimum, but a tui or more attractive ui via something like gum should also be supported."

## Clarifications

### Session 2026-11-08

- Q: When renewing an existing certificate, how should the system handle private key generation and the status of the previous certificate? (FR-009) → A: Generate a new private key by default (optional key reuse flag) and keep the old certificate active until expiry unless explicitly revoked
- Q: How should the system support signing a new Intermediate CA when the Root CA private key is stored on an offline (air-gapped) machine? (FR-004) → A: Support both direct signing (when Root key is accessible) and two-step CSR export / signed-cert import for air-gapped Root CAs
- Q: Which certificate file formats should the system support when issuing certificates and exporting full-chain bundles? (FR-006) → A: Output standard PEM files (`.pem`/`.crt` + `.key`) by default, with an option to also export PKCS#12 (`.p12`/`.pfx`) bundles
- Q: How should the system set the X.509 path-length constraint (`pathlen`) when creating a new Intermediate Signing CA? (FR-003) → A: Default to `pathlen:0` (leaf-signing only) with an explicit option/prompt to set a higher `pathlen` for series-capable parent intermediates
- Q: How should the system switch between non-interactive CLI mode and the interactive Terminal UI (TUI) mode? (FR-012) → A: Launch TUI when run with no args or `--tui`; prompt for missing args on a TTY; fail fast without prompting when `--non-interactive` or not a TTY

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Bootstrap Root and Intermediate CA Foundation (Priority: P1)

A home lab or network administrator wants to establish a trustworthy Certificate Authority foundation without manually writing complex cryptographic configuration files. The administrator initializes a Root CA with automatically generated configuration profiles, and then creates one or more Intermediate Signing CAs—either in parallel (e.g., separate intermediates for internal services, VPN, or IoT networks) or in series (chained multi-tier intermediates)—so that the Root CA private key can remain offline while intermediate CAs handle day-to-day signing.

**Why this priority**: Without a properly configured Root CA and at least one Intermediate Signing CA, no end-entity certificates can be safely issued. This is the core foundation of the entire system.

**Independent Test**: Can be fully tested by running the initialization workflow to create a Root CA and two Intermediate CAs (one parallel and one chained in series), then verifying that all required directories, configuration profiles, private keys (with restricted permissions), and valid CA certificate chains are generated and logged.

**Acceptance Scenarios**:

1. **Given** an uninitialized workspace, **When** the administrator runs the Root CA initialization command with subject details, **Then** the system generates the directory structure, configuration files, protected Root CA private key, self-signed Root CA certificate, and an initial audit log entry.
2. **Given** an initialized Root CA, **When** the administrator creates multiple Intermediate Signing CAs in parallel under the Root CA, **Then** each Intermediate CA receives its own isolated workspace, configuration, private key, and a valid CA certificate signed by the Root CA.
3. **Given** an existing active Intermediate CA, **When** the administrator creates a subordinate Intermediate Signing CA in series, **Then** the subordinate Intermediate CA is signed by the parent Intermediate CA and its chain of trust validates all the way back to the Root CA.

---

### User Story 2 - Issue End-Entity Certificates with Full-Chain Export (Priority: P1)

An administrator wants to issue TLS/SSL server or client certificates signed by a selected Intermediate CA for home lab services and devices, with the option to export the full certificate chain (leaf certificate plus all signing intermediate and root certificates as needed) in a single step so services can be configured immediately without manual file concatenation.

**Why this priority**: Issuing usable certificates for services and devices is the primary recurring value of a Home CA once the foundation is established.

**Independent Test**: Can be tested independently against an initialized Intermediate CA by issuing a certificate with Subject Alternative Names (SANs) and requesting full-chain export, then verifying that the leaf certificate, private key, and full-chain bundle pass cryptographic chain validation.

**Acceptance Scenarios**:

1. **Given** one or more active Intermediate Signing CAs, **When** the administrator requests a new certificate specifying a target Intermediate CA, subject name, and Subject Alternative Names (DNS names or IP addresses), **Then** the system generates the private key and signed leaf certificate with valid X.509 extensions.
2. **Given** a certificate issuance request with the full-chain export option enabled, **When** the certificate is generated, **Then** the system outputs a verified full-chain certificate bundle containing the leaf certificate followed by the complete signing Intermediate CA chain in standard order.
3. **Given** an existing issued certificate, **When** the administrator requests a full-chain export on demand, **Then** the system assembles and exports the complete certificate chain bundle to the specified destination.

---

### User Story 3 - Track Certificate Inventory, Expiration, and Renewals (Priority: P2)

An administrator wants visibility into all issued certificates across all Intermediate CAs, including their expiration dates and renewal status, so they can identify expiring or expired certificates and renew them seamlessly without reconstructing subject names or SANs from scratch.

**Why this priority**: After initial issuance, certificate lifecycle management (tracking expirations and renewing certificates before outages occur) prevents unexpected service disruptions.

**Independent Test**: Can be tested by issuing certificates with short and long validity periods, running the renewal/status inspection command to verify accurate expiration classification, and executing a renewal command on an expiring certificate to confirm a new certificate is issued with identical subject/SAN attributes and updated audit state.

**Acceptance Scenarios**:

1. **Given** a CA workspace containing active, expiring-soon, expired, and revoked certificates across multiple Intermediate CAs, **When** the administrator views the certificate inventory or renewal report, **Then** the system lists each certificate with its issuing CA, serial number, subject, expiration date, remaining days, and lifecycle status.
2. **Given** an existing issued certificate approaching expiration, **When** the administrator triggers a renewal for that certificate, **Then** the system generates and signs a replacement certificate preserving the original subject, SANs, and profile settings, updates the renewal tracking record, and optionally exports the renewed full chain.
3. **Given** a compromised or superseded certificate, **When** the administrator revokes the certificate, **Then** the system marks the certificate as revoked in the tracking inventory, updates the issuing CA's revocation list, and logs the revocation event.

---

### User Story 4 - Dual-Mode Experience: Command-Line Flags and Interactive Terminal UI (Priority: P3)

An administrator wants to automate routine certificate operations via non-interactive commands and flags in scripts, while also having an attractive interactive Terminal User Interface (TUI) with guided prompts, selection menus, and formatted status tables for manual administration across both Unix-like systems and Windows environments.

**Why this priority**: While CLI commands and flags provide essential scriptability, an interactive TUI dramatically lowers cognitive load during infrequent manual CA operations such as selecting among multiple parallel/series intermediates or reviewing renewals.

**Independent Test**: Can be tested by executing identical CA operations (such as listing renewals or issuing a certificate) first via non-interactive CLI flags and then via the interactive menu mode, verifying consistent results and graceful fallback if optional terminal styling helpers are absent.

**Acceptance Scenarios**:

1. **Given** a scripted automation context, **When** the administrator invokes any CA operation with complete command-line arguments and flags, **Then** the system executes non-interactively without blocking for user input and returns appropriate exit codes.
2. **Given** an interactive terminal session, **When** the administrator launches the interactive UI mode (or omits required parameters in interactive mode), **Then** the system presents guided menus and prompts to select the operation, target Intermediate CA, certificate parameters, and export options.
3. **Given** a system where optional enhanced terminal UI tooling is not installed, **When** the administrator runs interactive mode, **Then** the system gracefully falls back to built-in standard terminal menus and prompts without failing.

---

### Edge Cases

- **Duplicate Subject or Identifier**: What happens when an administrator attempts to initialize a Root CA, Intermediate CA, or leaf certificate with a name that already exists? The system MUST prevent accidental overwrite of existing active keys/certificates unless an explicit renewal or force-replace action is confirmed.
- **Offline Root CA Key Missing**: How does the system handle an attempt to create a new top-level Intermediate CA when the Root CA private key has been moved to offline storage? When the Root CA private key is not accessible locally, the system MUST offer or execute the two-step air-gapped workflow—generating the Intermediate CA private key and exporting a Certificate Signing Request (CSR) with clear instructions for signing on the offline Root CA host and importing the signed certificate back.
- **Expired or Revoked Signing Intermediate CA**: What happens when an administrator attempts to issue or renew a leaf certificate using an Intermediate CA that is itself expired or revoked? The system MUST block issuance and alert the administrator that the selected Intermediate CA is no longer valid for signing.
- **Invalid SANs or Validity Bounds**: What happens when a user requests a leaf certificate whose validity period exceeds the remaining validity of its signing Intermediate CA, or supplies malformed DNS/IP SAN entries? The system MUST validate inputs prior to signing and either cap validity / reject invalid parameters with a descriptive error.
- **Missing Optional UI Dependencies**: How does the system behave when an enhanced TUI helper is unavailable on the host OS? The system MUST automatically detect capability availability and fall back to standard built-in terminal prompts without interrupting the workflow.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: System MUST automatically generate all required cryptographic configuration profiles and directory structures needed to initialize a Root CA without manual configuration file editing.
- **FR-002**: System MUST support creating and managing multiple Intermediate Signing CAs in **parallel** (multiple independent Intermediate CAs signed directly by the Root CA).
- **FR-003**: System MUST support creating and managing Intermediate Signing CAs in **series** (subordinate Intermediate CAs signed by an upstream Intermediate CA to form a multi-tier chain). Intermediate CAs MUST default to a Basic Constraints path-length of `pathlen:0` (leaf-signing only) while providing an explicit option or prompt to configure a higher `pathlen` on parent intermediates intended to sign subordinate series intermediates.
- **FR-004**: System MUST enforce strict separation between Root CA operations (signing Intermediate CAs and Root revocation lists only) and Intermediate CA operations (signing subordinate intermediates or end-entity leaf certificates). System MUST support both direct signing (when the Root CA key is locally accessible) and a two-step air-gapped workflow (exporting an Intermediate CSR, signing it on the offline Root CA, and importing the signed certificate).
- **FR-005**: System MUST allow administrators to issue end-entity certificates (server, client, or combined profiles) signed by any specified active Intermediate CA, including support for Subject Alternative Names (DNS names and IP addresses).
- **FR-006**: System MUST provide an option during certificate creation—and as a standalone action for existing certificates—to export the full certificate chain bundle (leaf certificate plus the ordered chain of signing Intermediate CAs and optional Root CA certificate), outputting standard PEM files (`.pem`/`.crt` and `.key`) by default with an optional flag/prompt to also export a PKCS#12 (`.p12`/`.pfx`) bundle.
- **FR-007**: System MUST maintain a certificate inventory and renewal tracking registry across all managed CAs, recording serial number, subject, SANs, issuing CA, issuance date, expiration date, and lifecycle status (`Active`, `ExpiringSoon`, `Expired`, `Revoked`).
- **FR-008**: System MUST provide a renewal inspection capability that identifies certificates expiring within a configurable warning window (defaulting to 30 days) as well as already-expired certificates.
- **FR-009**: System MUST allow administrators to renew an existing certificate in a single workflow that reuses the certificate's recorded subject, SANs, profile, and issuing CA while recording the lineage between the old and renewed certificates. By default, renewal MUST generate a new private key (with an optional flag to reuse the existing private key) and MUST leave the previous certificate active until its natural expiration unless revocation is explicitly requested.
- **FR-010**: System MUST support revoking issued certificates and generating updated Certificate Revocation Lists (CRLs) for the corresponding CA.
- **FR-011**: System MUST provide a complete non-interactive Command-Line Interface (CLI) using subcommands and flags suitable for scripting and automation. When `--non-interactive` is specified or standard input is not an interactive TTY, missing required arguments MUST cause the command to fail immediately with a clear error message and non-zero exit code without prompting.
- **FR-012**: System MUST provide an interactive Terminal User Interface (TUI) mode that launches automatically when invoked with no arguments or an explicit `--tui`/`ui` command, and prompts for missing required arguments when a subcommand is run in an interactive TTY. The TUI MUST guide users through CA initialization, intermediate selection, certificate creation, full-chain export, and renewal management, utilizing enhanced terminal UI tooling when available and falling back to standard prompts when unavailable.
- **FR-013**: System MUST provide functional parity across both Unix-like environments (Linux/macOS) and Windows environments, operating on a consistent workspace structure and certificate inventory format.
- **FR-014**: System MUST enforce private key protection by setting restrictive file permissions on all generated private key files and never exposing private key material in logs or terminal output.
- **FR-015**: System MUST emit structured, timestamped audit log entries for all state-changing lifecycle events (CA initialization, intermediate creation, certificate issuance, full-chain export, renewal, and revocation).

### Key Entities

- **Root CA**: The top-level trust anchor containing its self-signed certificate, protected private key (designed for offline storage), serial/index state, revocation list, and generated configuration profile.
- **Intermediate Signing CA**: A subordinate authority signed either directly by the Root CA (parallel topology) or by another Intermediate CA (series topology), responsible for issuing leaf certificates or further subordinate intermediates and maintaining its own certificate chain bundle.
- **End-Entity (Leaf) Certificate**: A server, client, or device certificate signed by an Intermediate CA, associated with a private key, subject metadata, Subject Alternative Names (SANs), validity period, and optional exported full-chain bundle.
- **Renewal Tracking Record**: Metadata entry linking an issued certificate to its issuing Intermediate CA, profile attributes (subject, SANs, key usage), expiration timestamp, lifecycle status, and renewal lineage (predecessor/successor serial numbers).
- **Audit Log Entry**: A timestamped record of a CA lifecycle operation capturing the actor/command, target CA, certificate serial number, subject, action type, and outcome.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: An administrator can bootstrap a complete CA foundation (Root CA plus at least one Intermediate Signing CA) from an empty directory in under 2 minutes without manually editing any configuration files.
- **SC-002**: An administrator can issue a new end-entity certificate with Subject Alternative Names and an exported full-chain bundle in a single command or interactive flow in under 1 minute.
- **SC-003**: 100% of issued leaf certificates and exported full-chain bundles across both parallel and multi-tier series Intermediate CAs pass standard X.509 cryptographic chain verification against the Root CA.
- **SC-004**: Renewal tracking accurately identifies 100% of certificates expiring within the configured threshold window, and administrators can renew an expiring certificate in a single action without re-entering its original subject or SAN parameters.
- **SC-005**: All core CA workflows (foundation setup, parallel/series intermediate creation, leaf certificate issuance with full-chain export, and renewal tracking) operate with identical workspace compatibility across both Unix/Linux/macOS and Windows environments.

## Assumptions

- **Target Environment & Audience**: Designed for home lab operators, self-hosters, and small-scale private network administrators managing internal PKI on local machines or dedicated administrative hosts.
- **Default Validity Periods**: Unless overridden via flags or prompts, reasonable cryptographic defaults apply: Root CA validity defaults to 10 years (3650 days), Intermediate CA validity defaults to 5 years (1825 days), and End-Entity leaf certificate validity defaults to 1 year (397 days, aligning with modern browser/OS maximum leaf validity limits).
- **Default Renewal Warning Window**: Certificates within 30 days of expiration are flagged as `ExpiringSoon` by default unless a custom threshold is specified by the user.
- **Private Key Passphrase Handling**: Root and Intermediate CA private keys support passphrase protection by default (with support for non-interactive passphrase supply via file/environment variable for automated tests and CLI scripts), while leaf service certificates default to unencrypted private keys (with strict file permissions) so services can start unattended unless encryption is explicitly requested.
- **Cross-Platform Workspace Portability**: The generated CA directory structure, configuration files, and renewal tracking records use standard text-based formats so a CA workspace can be inspected or managed from either supported operating system environment.
