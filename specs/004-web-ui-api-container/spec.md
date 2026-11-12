# Feature Specification: Web Application, Automation API, Mobile Onboarding & Container Deployment

**Feature Branch**: `004-web-ui-api-container`

**Created**: 2026-11-12

**Status**: Draft

**Input**: User description: "**Problem**
Cli or tui ties cert management to a single machine
**Solution**
Create a web application to provide certificate status and management. Web interface should list current certs and expiration, provide options to download certs and chains, provide options to requesting leaf or intermediate certs, provide an end point to allow devices (android and ios ) to download and import certs. A api endpoint to allow tools such as ansible or terraform to request and download certs should also be available. Web app should be able to be packaged into a docker container with the cert workspace mounted as a volume. Cli and tui are the primary methods for interacting with homeCA,"

## Clarifications

### Session 2026-11-12

- Q: How should authentication be enforced for the web interface and automation API by default? (FR-009) → A: Option A — Support a configurable token (`HOMECA_API_TOKEN` / `--api-token`) that, when set, requires authentication for mutating endpoints and private-key/PKCS#12 downloads while keeping `/enroll` and public CA `.crt`/`.mobileconfig` downloads open; when unset, allow unauthenticated homelab access with a startup warning if bound to `0.0.0.0`.
- Q: How should the automation API handle repeated certificate requests from tools like Ansible or Terraform, and what should the response payload include? (FR-006) → A: Option A — Support idempotent `ensure` semantics (returning the existing active certificate or auto-renewing if expiring within `renew_within_days`) and include `cert_pem`, `fullchain_pem`, `fullchain_root_pem`, and `key_pem` inline in the JSON response alongside dedicated `GET` file download endpoints.
- Q: How should the mobile device onboarding endpoint package and serve certificates for iOS and Android devices? (FR-005) → A: Option A — Serve a unified Apple Configuration Profile (`.mobileconfig`, `application/x-apple-aspen-config`) bundling the Root CA and all active Intermediate CAs for iOS/iPadOS/macOS, alongside individual and bundled `.crt` downloads (`application/x-x509-ca-cert`) for Android and a self-contained SVG QR code on `/enroll`.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Web Dashboard for Certificate Inventory, Downloads, and Certificate Issuance (Priority: P1)

An administrator wants to inspect certificate health, download certificate chains, and request new leaf or intermediate certificates from any browser on their network without having to SSH into the machine hosting the HomeCA workspace. The administrator opens the HomeCA web interface, views the Root CA, Intermediate CAs, and all issued leaf certificates with live expiration indicators (`Active`, `ExpiringSoon`, `Expired`, `Revoked`), downloads certificate bundles (`.crt.pem`, `fullchain.pem`, `fullchain-root.pem`, `.p12`), and submits a form to issue a new leaf certificate or Intermediate CA.

**Why this priority**: Decouples day-to-day visibility, certificate downloads, and issuance from single-machine terminal access while keeping the existing `$HOMECA_DIR` workspace as the single source of truth.

**Independent Test**: Start the HomeCA web server against a test workspace containing a Root CA, an active Intermediate CA, and an issued leaf certificate; verify via HTTP client requests that the dashboard renders the CA hierarchy and certificate expiration statuses, serves certificate/chain downloads, and issues new leaf and intermediate certificates that immediately appear in `$HOMECA_DIR/inventory.json` and `audit.jsonl`.

**Acceptance Scenarios**:

1. **Given** an initialized HomeCA workspace with a Root CA, Intermediate CAs, and issued leaf certificates, **When** an administrator visits the web dashboard, **Then** the interface lists all CAs and leaf certificates along with their serial numbers, subjects, SANs, issuing CA, expiration dates, and computed status (`Active`, `ExpiringSoon`, `Expired`, `Revoked`, or `PendingCSR`).
2. **Given** an active leaf certificate or CA in the web interface, **When** the user selects a download option (Certificate PEM, Full Chain PEM, Full Chain with Root PEM, PKCS#12 `.p12`, or CA Trust Bundle), **Then** the browser downloads the requested artifact with the appropriate filename and content type.
3. **Given** an active Intermediate CA in the workspace, **When** an administrator submits a leaf certificate request via the web interface (specifying CA, common name, SANs, profile, and validity days), **Then** the certificate is signed by the selected Intermediate CA, recorded in `inventory.json` and `audit.jsonl`, and made available for download.
4. **Given** a request to create a new Intermediate CA via the web interface, **When** the Root CA key is available (or when offline CSR mode is selected because the Root CA key is air-gapped), **Then** the system either issues and activates the new Intermediate CA or generates a downloadable Intermediate CSR (`PendingCSR`) without violating offline Root CA isolation.

---

### User Story 2 - Programmatic REST API for Infrastructure Automation (Ansible, Terraform, CI/CD) (Priority: P1)

A DevOps or homelab automation engineer wants tools such as Ansible playbooks, Terraform providers/provisioners, or CI/CD pipelines to programmatically query certificate status, request new certificates, renew expiring certificates, and download certificate chains over HTTP. The engineer configures their automation tool with the HomeCA API endpoint (and API authentication token) to provision and retrieve certificates idempotently.

**Why this priority**: Infrastructure-as-Code tools (Ansible, Terraform) require structured JSON endpoints with deterministic status codes and idempotent semantics so services can be provisioned with valid TLS certificates automatically.

**Independent Test**: Issue HTTP JSON requests against the `/api/v1/...` endpoints to list CAs and certificates, request a new leaf certificate, request an Intermediate CA, renew an existing certificate, and download the resulting PEM/chain material; verify response schemas, HTTP status codes, and workspace persistence.

**Acceptance Scenarios**:

1. **Given** an automation client (such as Ansible `uri` module or Terraform HTTP/REST provider), **When** it sends a `POST` request to the certificate issuance API endpoint with JSON parameters (`ca`, `name`, `cn`, `san`, `profile`, `days`), **Then** the API issues the certificate and returns a structured JSON response containing certificate metadata (`cert_id`, `serial`, `not_before`, `not_after`, `status`) and PEM/chain payloads (or download URLs).
2. **Given** an automation client querying certificate inventory or expiration status via `GET` API endpoints, **When** it filters by CA, certificate name, or `expiring_within` days, **Then** the API returns a JSON array matching the CLI `--json` schema so automation scripts can decide whether a certificate needs renewal.
3. **Given** an API endpoint protected by authentication, **When** an unauthenticated or invalidly authenticated client attempts to request, renew, or revoke a certificate or download private key material, **Then** the API rejects the request with `401 Unauthorized` or `403 Forbidden`.

---

### User Story 3 - Mobile Device (Android & iOS/iPadOS) Trust Onboarding Endpoint (Priority: P2)

A user on an Android phone/tablet or an iOS/iPadOS device wants to import the HomeCA trust certificates so mobile browsers and apps trust internal homelab services without transferring files over USB or email. The user navigates to the HomeCA device onboarding URL (or scans a QR code displayed on the web dashboard) and taps a platform-specific button to download and trigger native OS certificate/profile installation.

**Why this priority**: Mobile devices cannot run the HomeCA Bash or PowerShell scripts directly; serving native mobile onboarding payloads over HTTP with the exact MIME types required by Android and iOS eliminates the most painful manual step of mobile CA setup.

**Independent Test**: Query the mobile onboarding page and download endpoints for Android and iOS, verifying that the Android endpoint returns the CA certificate with `Content-Type: application/x-x509-ca-cert` and the iOS endpoint returns a valid Apple `.mobileconfig` XML plist with `Content-Type: application/x-apple-aspen-config` containing the Root CA and active Intermediate CA payloads.

**Acceptance Scenarios**:

1. **Given** an iOS, iPadOS, or macOS device browsing the mobile onboarding endpoint, **When** the user selects the Apple configuration profile download, **Then** the server responds with a valid `.mobileconfig` configuration profile (`Content-Type: application/x-apple-aspen-config`) embedding the Root CA and all active Intermediate CAs so the device immediately prompts to install the trust profile.
2. **Given** an Android device browsing the mobile onboarding endpoint, **When** the user selects the Android CA certificate download, **Then** the server responds with the CA certificate in DER/PEM format with `Content-Type: application/x-x509-ca-cert` so Android launches its native Certificate Installer dialog.
3. **Given** a user viewing the HomeCA web dashboard on a desktop browser, **When** they open the Mobile Onboarding section, **Then** the page provides direct download links, step-by-step platform trust instructions (e.g., iOS *Certificate Trust Settings* and Android *Encryption & credentials*), and a scannable QR code/URL pointing to the onboarding endpoint.

---

### User Story 4 - Containerized Deployment with Mounted Workspace Volume & CLI/TUI Coexistence (Priority: P2)

An administrator wants to run the HomeCA web application and API server inside a Docker/OCI container with the existing certificate workspace (`$HOMECA_DIR`) mounted as a host volume, while continuing to use the HomeCA CLI and TUI as the primary management interfaces on the host or via `docker exec`.

**Why this priority**: Container packaging makes the web/API server portable across NAS appliances, Docker hosts, and homelab servers while sharing the exact same `$HOMECA_DIR` files used by the CLI and TUI.

**Independent Test**: Build/validate the container definition (`Dockerfile` and `compose.yaml`) and run the server against a mounted `$HOMECA_DIR` directory while simultaneously executing CLI commands (`homeca cert list`, `homeca renew status`) against the same workspace, verifying that changes made via CLI immediately reflect in the web/API server and vice versa without workspace corruption.

**Acceptance Scenarios**:

1. **Given** an existing `$HOMECA_DIR` workspace on the host, **When** the administrator starts the HomeCA container with `$HOMECA_DIR` mounted at the container workspace path (e.g., `/var/lib/homeca`), **Then** the web application and API immediately serve the existing CAs, certificate inventory, and audit logs without requiring data migration.
2. **Given** the CLI and TUI are the primary methods for interacting with HomeCA, **When** certificates are issued, renewed, or revoked via the CLI/TUI while the web application is running (or vice versa), **Then** both interfaces read and write the canonical workspace files (`inventory.json`, `audit.jsonl`, `ca-meta.json`) safely without race conditions or schema drift.
3. **Given** a non-containerized Linux or Windows host, **When** the administrator runs the built-in CLI subcommand (`homeca serve` / `homeca.ps1 serve`), **Then** the web application and API start directly using the local workspace without requiring Docker.

---

### Edge Cases

- **Concurrent CLI/TUI and Web/API Mutations**: What happens if an administrator runs a CLI certificate issuance command at the exact moment an Ansible playbook requests a certificate via the API? All state-changing operations MUST use workspace file locking and delegate to the core HomeCA CLI/library routines so OpenSSL serial files, `index.txt`, `inventory.json`, and `audit.jsonl` are never corrupted by concurrent writes.
- **Offline / Air-Gapped Root CA During Web/API Intermediate Requests**: What happens when a user or API client requests a new Intermediate CA bridged to the Root CA while the Root CA private key is offloaded (`storage_mode: "offline-media"` or `"hardware"`)? The web UI and API MUST respect Constitution Principle IV: they MUST either generate a `PendingCSR` Intermediate CA (returning the CSR for offline signing) or reject direct Root signing with a clear status message explaining that the Root CA private key is offline.
- **Private Key Access & Authentication**: Unlike public CA certificates and mobile onboarding profiles (which are public trust anchors), issuing/revoking certificates and downloading leaf private keys or PKCS#12 identity bundles are privileged operations. How are they protected? Mutating operations and private-key downloads MUST require authentication when an API token / admin credential is configured (or explicit opt-in for unauthenticated local mode), while public CA trust downloads (`/enroll`, CA `.crt` / `.mobileconfig`) remain accessible to client devices.
- **Uninitialized Workspace on Container Startup**: What happens when the container starts with an empty mounted volume? The web interface and API MUST start cleanly, report that the workspace is not yet initialized, and allow initializing the Root CA (or guide the administrator to initialize via CLI/TUI or web setup).

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: HomeCA MUST provide a web application and HTTP server (launchable via `homeca serve` / `homeca.ps1 serve` and via Docker container) that operates directly on the shared `$HOMECA_DIR` workspace while preserving the CLI and TUI as the primary management interfaces.
- **FR-002**: The web interface MUST display the current CA hierarchy (Root CA and Intermediate CAs with status, path length, storage mode, and expiration) and the complete certificate inventory (`Active`, `ExpiringSoon`, `Expired`, `Revoked`) with expiration countdowns and filtering.
- **FR-003**: The web interface and API MUST provide options to download public CA certificates (`.crt.pem`), CA chains (`chain.pem`), leaf certificates (`.crt.pem`), full chains (`fullchain.pem` and `fullchain-root.pem`), PKCS#12 bundles (`.p12`), and Java truststores (`.p12`).
- **FR-004**: The web interface and API MUST support requesting (issuing) new leaf certificates (specifying issuing Intermediate CA, common name, SANs, profile `server|client|both`, and validity days), renewing existing leaf certificates, revoking leaf certificates, and requesting new Intermediate CAs (supporting both online signing and offline CSR generation when the Root CA key is offline).
- **FR-005**: The web server MUST provide a dedicated mobile and client device onboarding endpoint (`/enroll`) that serves:
  - A unified Apple Configuration Profile (`.mobileconfig` with `Content-Type: application/x-apple-aspen-config`) bundling the Root CA and all active Intermediate CAs for one-tap iOS, iPadOS, and macOS import.
  - Android-compatible CA certificate downloads (individual and combined `.crt` / `.cer` with `Content-Type: application/x-x509-ca-cert`) for the Root CA and active Intermediate CAs, accompanied by a self-contained SVG QR code and step-by-step platform import instructions.
- **FR-006**: The server MUST expose a versioned REST/JSON API (`/api/v1/...`) consumable by automation tools such as Ansible and Terraform to list CAs and certificates, check expiration/renewal status, issue or renew leaf certificates with idempotent `ensure` semantics (returning existing valid certificates or auto-renewing when within `renew_within_days`, and returning `cert_pem`, `fullchain_pem`, `fullchain_root_pem`, and `key_pem` inline in the JSON payload), create Intermediate CAs, revoke certificates, and download individual certificate/chain/key artifacts via `GET` endpoints.
- **FR-007**: All certificate issuance, renewal, revocation, and Intermediate CA creation actions triggered via the web UI or REST API MUST delegate to the canonical HomeCA CLI/library logic, enforce workspace-level concurrency locking, and append structured audit records to `$HOMECA_DIR/audit.jsonl`.
- **FR-008**: The repository MUST include a production-ready `Dockerfile` and `compose.yaml` (Docker Compose) configuration that packages the HomeCA web application, API, and CLI with `$HOMECA_DIR` mounted as a persistent volume (e.g., `/var/lib/homeca`).
- **FR-009**: The web UI and REST API MUST support configurable token authentication (`HOMECA_API_TOKEN` or `--api-token <token>` via `Authorization: Bearer <token>`, `X-API-Key`, or web session token) that, when configured, protects all mutating endpoints and private-key/PKCS#12 downloads while keeping `/enroll` and public CA `.crt`/`.mobileconfig` trust downloads open; when unset, it MUST allow unauthenticated homelab access and emit a startup warning if bound to `0.0.0.0`.

### Key Entities

- **Web / API Server Instance**: A lightweight HTTP service (`homeca serve`) bound to a configurable host and port (default `0.0.0.0:8080` in container, `127.0.0.1:8080` on host CLI) reading and mutating `$HOMECA_DIR` under an exclusive workspace lock for write operations.
- **Mobile Onboarding Profile (`.mobileconfig` / `x509-ca-cert`)**: A generated Apple Configuration Profile XML plist or DER/PEM certificate stream containing the HomeCA Root CA and active Intermediate CA certificates with platform-required MIME headers for one-tap iOS and Android trust installation.
- **Automation API Request / Response**: Structured JSON payloads under `/api/v1/` enabling declarative automation tools (Ansible, Terraform) to query inventory, issue or renew certificates idempotently, and retrieve certificate chains and private keys.
- **Container Runtime Artifact**: The `Dockerfile` and `compose.yaml` definition bundling the HomeCA runtime, `openssl`, `jq`, and web server with a volume mount point (`/var/lib/homeca`) mapped to `HOMECA_DIR`.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Administrators can view all CAs and issued certificates, check expiration status, and download any certificate or chain bundle through the web interface in under 3 clicks.
- **SC-002**: Automation tools (Ansible, Terraform, or `curl`/`jq` scripts) can request a new leaf certificate and retrieve its signed certificate, full chain, and private key via a single API call (or idempotent ensure workflow) in under 5 seconds.
- **SC-003**: iOS/iPadOS and Android devices visiting the mobile onboarding endpoint receive platform-compliant trust payloads (`application/x-apple-aspen-config` `.mobileconfig` and `application/x-x509-ca-cert` `.crt`) that trigger native OS certificate/profile import dialogs without manual file conversion.
- **SC-004**: 100% of certificates issued, renewed, or revoked via the web UI or REST API are immediately visible in the CLI/TUI (`homeca cert list`, `homeca renew status`) and recorded in `audit.jsonl`, with zero workspace corruption under concurrent access.
- **SC-005**: The Docker container builds cleanly and starts serving an existing mounted `$HOMECA_DIR` workspace in under 5 seconds with zero manual configuration edits inside the container.

## Assumptions

- The CLI (`bin/homeca` and `bin/homeca.ps1`) and interactive TUI remain the primary interfaces and the authoritative implementation of all cryptographic and workspace operations; the web application and REST API act as an HTTP presentation and automation layer on top of `$HOMECA_DIR` and the core CLI commands.
- To honor Constitution Principle I (*Simplicity & Automation — minimal external runtime dependencies*), the web application and REST API will use lightweight, standard runtime components (such as Python 3's standard library `http.server` / WSGI with zero external PyPI package requirements, invoking `bin/homeca` under a `flock` / file lock) so it runs out of the box on standard Linux hosts and in minimal Alpine/Debian Docker containers.
- Mobile device onboarding (`/enroll`) only distributes **public** CA trust anchors (Root CA and active Intermediate CA certificates) and never exposes CA private keys.
