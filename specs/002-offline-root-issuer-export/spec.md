# Feature Specification: Offline Root CA Storage & Intermediate Issuer Export

**Feature Branch**: `002-offline-root-issuer-export`

**Created**: 2026-11-10

**Status**: Draft

**Input**: User description: "**problem**
We need a way to manage offline storage of root CA as well as exporting intermediate certs to pupulate in other issuers.
**solution**
Storing root CA keys in offline storage , smart card, or yubikey shoul be supported if required libraries/applications are available.  There should be an option for exporting intermediate certs and keys so they can be used by an issuer to create certs. When exporting an intermedia, the full cert chain should be included. There should also be an option for exporting cert-manager kubernetes manifests."

## Clarifications

### Session 2026-11-10

- Q: When exporting an Intermediate CA for external issuers and `cert-manager` manifests, which certificates should be included inside the `fullchain.pem` file (and the `cert-manager` Secret's `tls.crt` field)? (FR-001) → A: Include the active Intermediate CA, any upstream series intermediates, AND the Root CA in `fullchain.pem` / `tls.crt` by default (plus standalone `ca.crt.pem` on disk / `ca.crt` in Secret, with `--exclude-root` option)
- Q: How should the system provision and use a Root CA private key with a smart card or YubiKey hardware token? (FR-007) → A: Support both on-token key generation (during `root init`) and importing an existing Root CA key onto a smart card / YubiKey, plus hardware-backed intermediate signing
- Q: When exporting an Intermediate CA's private key for external issuers or `cert-manager` manifests, how should passphrase encryption on the exported key be handled? (FR-001) → A: Export an unencrypted private key (`0600` permissions) by default for immediate external issuer & `cert-manager` compatibility, with an optional `--encrypt-key` flag
- Q: When offloading the Root CA to an external offline storage directory (such as a removable drive), which artifacts should be placed on the offline media? (FR-005) → A: Move the Root CA private key (removing local key) AND copy Root CA public cert/state (`ca.crt.pem`, `ca-meta.json`, `index.txt`, `serial`) to the offline path

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Export Intermediate CA Signing Bundle with Full Chain (Priority: P1)

A home lab or infrastructure administrator wants to export an Intermediate Signing CA—including its private key, intermediate certificate, full upstream certificate chain, and Root CA certificate—so that an external certificate issuer (such as an internal ACME responder, reverse proxy, VPN server, or service mesh) can dynamically issue and sign certificates trusted by the Root CA.

**Why this priority**: Delegating day-to-day certificate issuance to automated external issuers is the primary reason for creating dedicated parallel or series Intermediate CAs, and requires a complete, properly ordered chain plus private key export.

**Independent Test**: Can be fully tested by initializing a Root CA and a parallel or series Intermediate CA, running the intermediate issuer export workflow to a target directory, and verifying that the exported private key, intermediate certificate, full-chain bundle, and root CA certificate are present, have restricted permissions on private material, and pass cryptographic chain validation.

**Acceptance Scenarios**:

1. **Given** an active Intermediate Signing CA (parallel or series), **When** the administrator exports the Intermediate CA for external issuer use to a target directory, **Then** the system exports the Intermediate CA private key, Intermediate CA certificate, the full certificate chain (ordered from the exported Intermediate CA through any upstream series intermediates to the Root CA), and the standalone Root CA certificate.
2. **Given** a multi-tier series Intermediate CA, **When** the administrator exports that subordinate Intermediate CA, **Then** the exported full-chain file includes the subordinate Intermediate CA certificate followed by all upstream Intermediate CA certificates and the Root CA certificate in standard verification order.
3. **Given** an Intermediate CA export request, **When** the export completes, **Then** all exported files Containing private key material have strict owner-only file permissions enforced and an audit log entry is recorded.

---

### User Story 2 - Export Kubernetes cert-manager Issuer Manifests (Priority: P1)

A Kubernetes administrator wants to export an Intermediate Signing CA directly as a ready-to-apply `cert-manager` manifest (containing the Kubernetes TLS `Secret` with the full certificate chain, private key, and Root CA certificate, plus the `Issuer` or `ClusterIssuer` resource definition) so their cluster can immediately issue trusted TLS certificates without manual base64 encoding or YAML templating.

**Why this priority**: `cert-manager` is one of the most common consumers of private Intermediate CAs in home labs and private clouds; manual base64 encoding and chain ordering in Kubernetes Secrets is error-prone and tedious.

**Independent Test**: Can be fully tested by exporting an active Intermediate CA with the `cert-manager` manifest option enabled, then validating that the generated YAML manifest contains a well-formed `Secret` (`tls.crt` containing the full chain, `tls.key` containing the unencrypted private key, and `ca.crt` containing the Root CA) and a matching `Issuer` or `ClusterIssuer` resource referencing that Secret.

**Acceptance Scenarios**:

1. **Given** an active Intermediate Signing CA, **When** the administrator exports the Intermediate CA with the `cert-manager` manifest option enabled, **Then** the system generates a Kubernetes manifest containing a `kubernetes.io/tls` `Secret` (with base64-encoded `tls.crt` full chain, `tls.key` private key, and `ca.crt` Root certificate) and a corresponding `cert-manager.io/v1` `ClusterIssuer` or namespace-scoped `Issuer`.
2. **Given** a `cert-manager` manifest export with custom namespace, secret name, or issuer name parameters, **When** the manifest is generated, **Then** the `Secret` and `Issuer`/`ClusterIssuer` metadata and cross-references reflect the requested names and target namespace.
3. **Given** a generated `cert-manager` manifest file, **When** the file is written to disk, **Then** the system enforces restrictive owner-only file permissions (`0600`) on the manifest because it embeds the Intermediate CA's private key.

---

### User Story 3 - Manage Offline Root CA Key Storage, Smart Cards, and YubiKeys (Priority: P2)

A security-conscious administrator wants built-in workflows to store and use the Root CA private key in offline removable storage (such as an encrypted external drive) or on a hardware security token (smart card or YubiKey) when required host libraries and tools are installed, so that the Root CA private key is never left exposed on the active filesystem between intermediate signing ceremonies.

**Why this priority**: Protecting the Root CA private key offline or inside a hardware token prevents a compromise of the administrative workstation from compromising the entire PKI root of trust.

**Independent Test**: Can be tested by executing the offline storage detach/move and restore/sign workflows against a simulated removable media path, and by testing hardware token capability detection, token-backed signing invocation, and graceful error/fallback reporting when hardware token utilities are absent.

**Acceptance Scenarios**:

1. **Given** an initialized Root CA with a local private key, **When** the administrator runs the offline key offload/detach workflow specifying an external storage path (e.g., a mounted USB drive), **Then** the system moves the Root CA private key to the external location, records the offline storage mode in Root CA metadata, verifies no local copy remains in the workspace, and logs the event.
2. **Given** a Root CA whose private key resides on external offline storage, **When** the administrator signs a new Intermediate CA by referencing the mounted offline key path (or temporarily restoring and re-detaching the key), **Then** the Root CA signs the Intermediate CA certificate without leaving the Root CA private key persisted in the active local workspace.
3. **Given** a host environment where smart card / YubiKey hardware token tools and libraries are installed, **When** the administrator configures or invokes Root CA key operations using a smart card or YubiKey provider, **Then** the system delegates Root CA key generation, public certificate extraction, or intermediate CSR signing to the hardware token without exporting the private key to disk.
4. **Given** a host environment where smart card / YubiKey libraries or utilities are NOT installed, **When** the administrator checks hardware readiness or attempts a smart card / YubiKey operation, **Then** the system detects the missing dependencies and reports a clear, actionable list of required libraries/applications while continuing to support file-based offline storage.

---

### Edge Cases

- **Missing Hardware Token Libraries or Unplugged Token**: What happens when a user requests smart card or YubiKey Root CA storage on a system missing the required PKCS#11 / PIV utilities, or when no hardware token is inserted? The system MUST pre-check required utilities and token presence, failing fast with an actionable diagnostic message listing the missing tool/library or token status without corrupting the workspace.
- **Passphrase-Protected Intermediate Key in Automated Issuers (`cert-manager`)**: How does the system handle exporting an Intermediate CA whose private key is passphrase-encrypted when generating a `cert-manager` Secret (which requires an unencrypted `tls.key`)? The system MUST decrypt the exported key copy using the provided passphrase when assembling the `cert-manager` Secret (or prompt for the passphrase), while keeping the workspace's primary key untouched.
- **Unmounted Offline Storage Media**: What happens when an administrator attempts to offload the Root CA key to a destination directory that does not exist or is not writable, or attempts to sign using an unmounted offline media path? The system MUST validate destination accessibility before moving or deleting any key material and abort safely if the offline path is unavailable.
- **Accidental Overwrite of Exported Issuer Bundles or Manifests**: What happens when the target export directory or manifest file already exists? The system MUST protect existing exported key/manifest files or require confirmation/`--force` when overwriting existing sensitive exports.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: System MUST provide an Intermediate CA export workflow that exports the Intermediate CA's certificate, private key, full certificate chain (`fullchain.pem`, ordered from the Intermediate CA through any upstream series intermediates and including the Root CA by default, with an optional `--exclude-root` flag), and standalone Root CA certificate (`ca.crt.pem`) to a specified destination directory.
- **FR-002**: System MUST support an option to export an Intermediate Signing CA as a Kubernetes `cert-manager` YAML manifest containing both a `kubernetes.io/tls` `Secret` (`tls.crt` with the full chain including Root CA by default unless `--exclude-root` is specified, `tls.key` with the private key, and `ca.crt` with the Root CA certificate) and a `cert-manager.io/v1` `Issuer` or `ClusterIssuer` resource.
- **FR-003**: System MUST allow administrators to customize the `cert-manager` manifest metadata, including choosing between `ClusterIssuer` (default) and namespace-scoped `Issuer`, and specifying the issuer name, secret name, and target Kubernetes namespace.
- **FR-004**: System MUST enforce restrictive owner-only file permissions (`0600`) on all exported Intermediate CA private key files and on generated `cert-manager` manifest files containing embedded private keys. Exported Intermediate CA private keys MUST be unencrypted by default for immediate external issuer and `cert-manager` compatibility, with an optional `--encrypt-key` flag to export a passphrase-protected key when desired.
- **FR-005**: System MUST provide an offline Root CA key management workflow to offload (move/detach) the Root CA private key (`ca.key.pem`) to an external offline storage directory, copy the Root CA public certificate and state (`ca.crt.pem`, `ca-meta.json`, `index.txt`, `serial`, `crlnumber`) to that offline directory as a self-contained portable Root CA bundle, verify integrity at the destination, remove the local private key from the active workspace, and update Root CA metadata to reflect offline status.
- **FR-006**: System MUST allow signing Intermediate CAs using an offline Root CA key directly from a mounted external storage path without permanently restoring the Root CA private key into the active workspace.
- **FR-007**: System MUST support Root CA private key operations via smart card or YubiKey hardware tokens when the required host libraries and applications are available—including both on-token Root CA key generation during `root init`, importing/migrating an existing Root CA private key onto the hardware token, and hardware-backed Intermediate CA signing.
- **FR-008**: System MUST provide a capability check that detects whether required smart card / YubiKey libraries and CLI applications are installed on the host and reports clear diagnostic guidance when optional hardware dependencies are missing.
- **FR-009**: System MUST expose all new offline Root CA storage and Intermediate CA issuer/manifest export capabilities through both non-interactive CLI subcommands/flags and the interactive Terminal User Interface (TUI) across both supported shell environments (Bash and PowerShell).
- **FR-010**: System MUST record structured, timestamped audit log entries in `audit.jsonl` for all Root CA key offload/restore/hardware operations and all Intermediate CA issuer/manifest export operations, without ever logging private key contents.

### Key Entities

- **Root CA Storage Profile**: Extended metadata in `root/ca-meta.json` tracking where the Root CA private key resides (`local`, `offline-media`, `smartcard`, or `yubikey`), external media path hint or hardware token slot/URI identifier, and current key availability status.
- **Intermediate Issuer Export Bundle**: A portable directory package for an Intermediate Signing CA containing `intermediate.crt.pem`, `intermediate.key.pem`, `fullchain.pem` (intermediate + upstream intermediates + Root CA), `ca.crt.pem` (Root CA), and optional PKCS#12 archive.
- **cert-manager Manifest Artifact**: A Kubernetes YAML document bundling a `v1/Secret` (`type: kubernetes.io/tls`) and a `cert-manager.io/v1` `Issuer` or `ClusterIssuer` resource pre-populated with base64-encoded full-chain certificate, private key, and Root CA trust anchor.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: An administrator can export a complete Intermediate CA issuer bundle (certificate, private key, and verified full chain) or a ready-to-apply Kubernetes `cert-manager` manifest in a single command or interactive flow in under 30 seconds.
- **SC-002**: 100% of exported Intermediate CA full-chain bundles (across both parallel and multi-tier series topologies) pass cryptographic chain validation back to the Root CA and contain all certificates in standard leaf-to-root order.
- **SC-003**: 100% of generated `cert-manager` manifests contain valid base64-encoded `tls.crt`, `tls.key`, and `ca.crt` fields whose decoded contents match the Intermediate CA full chain, private key, and Root CA certificate respectively, with `0600` file permissions enforced.
- **SC-004**: Moving a Root CA private key to offline storage leaves zero private key files in the active `$HOMECA_DIR/root/private/` directory while still allowing 100% of Intermediate CA signing operations to succeed when the external offline key path or hardware token is supplied.
- **SC-005**: On systems without smart card or YubiKey hardware utilities installed, 100% of hardware readiness checks and hardware-mode invocations fail gracefully with a clear diagnostic report of missing dependencies without crashing or altering existing workspace state.

## Assumptions

- **Kubernetes `cert-manager` API Version**: Generated manifests target the standard stable `cert-manager.io/v1` API (`Issuer` and `ClusterIssuer`) and standard Kubernetes `v1` `Secret` (`type: kubernetes.io/tls`), defaulting to `ClusterIssuer` and namespace `cert-manager` for cluster-scoped secret storage unless overridden.
- **Full Chain Ordering for External Issuers**: When exporting an Intermediate CA for external issuers and `cert-manager`, `fullchain.pem` (and `tls.crt`) is ordered starting with the exported Intermediate CA certificate, followed by any upstream Intermediate CA certificates, and ending with the Root CA certificate.
- **Smart Card & YubiKey Optional Dependencies**: Hardware token support relies on standard host tools/libraries (such as OpenSSL PKCS#11 engine/provider, `pkcs11-tool`, or `ykman` / `yubico-piv-tool`, with PIV slot `9c` Digital Signature as the default slot). These tools are optional on the host OS; file-based local and offline storage always work without extra dependencies.
