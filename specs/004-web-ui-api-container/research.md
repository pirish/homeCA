# Phase 0 Research: Web Application, Automation API, Mobile Onboarding & Container Deployment

**Feature**: `004-web-ui-api-container`  
**Date**: 2026-11-12

---

## 1. Web & API Server Technology Stack (Python 3 Standard Library)

- **Decision**: Implement the HomeCA web application and REST API server in **Python 3** (`lib/web/server.py` and `lib/web/qrcode_svg.py`) using only the Python 3 standard library (`http.server.ThreadingHTTPServer`, `urllib.parse`, `json`, `plistlib`, `hmac`, `base64`, `uuid`, `fcntl`, `subprocess`, `html`), launched via `homeca serve` / `homeca.ps1 serve`.
- **Rationale**:
  - Directly satisfies the user preference for a Python-based solution while strictly upholding **Constitution Principle I (Simplicity & Automation)**: zero external PyPI packages (`pip`), virtual environments, or compiled native extensions are required.
  - `python3` (3.13.2 on the target environment, 3.9+ across modern Linux/macOS/Windows and Alpine/Debian containers) provides built-in HTTP server threading, XML Plist generation (`plistlib`) for Apple `.mobileconfig` profiles, constant-time token comparison (`hmac.compare_digest`), and file locking (`fcntl.flock`).
- **Alternatives Considered**:
  - *FastAPI / Flask / Gunicorn*: Requires managing a Python virtualenv and external PyPI wheels on the host, violating Constitution Principle I ("External runtime dependencies MUST be kept to an absolute minimum").
  - *Go / Rust binary*: Introduces a compiled toolchain build step into an otherwise pure scripting/interpreted repository.

---

## 2. Coexistence with CLI & TUI (Single Source of Truth & Workspace Locking)

- **Decision**: Keep `bin/homeca` (and `bin/homeca.ps1`) as the canonical execution engine for all state-changing PKI operations. Both the CLI/TUI and the Python web/API server coordinate writes through an advisory workspace lockfile (`$HOMECA_DIR/.homeca.lock`).
- **Rationale**:
  - The user specified that "Cli and tui are the primary methods for interacting with homeCA." By having the Python web/API server invoke `bin/homeca --non-interactive ...` under `$HOMECA_DIR/.homeca.lock` (and adding lock acquisition to `homeca_with_lock` in `lib/bash/common.sh`), OpenSSL `serial`, `index.txt`, `inventory.json`, and `audit.jsonl` are guaranteed never to suffer concurrent write corruption.
  - Read operations (`GET /`, `GET /api/v1/cas`, `GET /api/v1/certs`, `GET /api/v1/renew/status`) read `$HOMECA_DIR/root/ca-meta.json`, `$HOMECA_DIR/intermediates/*/ca-meta.json`, and `$HOMECA_DIR/inventory.json` (or invoke `bin/homeca --json renew status`), ensuring 100% schema consistency with the CLI.
- **Alternatives Considered**:
  - *Re-implementing OpenSSL signing logic in Python (`cryptography` library)*: Would duplicate X.509 extension templates, serial tracking, and audit logging across two codebases and risk subtle drift between CLI-issued and Web/API-issued certificates.

---

## 3. Idempotent Automation API for Ansible & Terraform

- **Decision**: Expose a versioned REST API under `/api/v1/` where `POST /api/v1/certs` supports idempotent `ensure` semantics by default (`"ensure": true`, with optional `"renew_within_days": 30` and `"force": false`) and returns inline PEM material (`cert_pem`, `chain_pem`, `fullchain_pem`, `fullchain_root_pem`, and `key_pem`) alongside certificate metadata.
- **Rationale**:
  - Ansible (`ansible.builtin.uri`) and Terraform (`restapi` / `http` / external data sources) execute declaratively on every run. With `ensure: true`:
    1. If an `Active` certificate for `(ca, name)` already exists and is not expiring within `renew_within_days`, the server returns `200 OK` with `"action": "existing"` and the existing PEM bundle without re-issuing or creating duplicate serials.
    2. If an `Active` certificate exists but expires within `renew_within_days`, the server runs `homeca cert renew --ca <ca> --name <name> --full-chain --include-root --pkcs12` and returns `200 OK` with `"action": "renewed"` and the new PEM bundle.
    3. If no active certificate exists (or `"ensure": false`), the server runs `homeca cert create ... --full-chain --include-root --pkcs12` and returns `201 Created` with `"action": "created"` and the new PEM bundle.
- **Alternatives Considered**:
  - *Multi-step polling or CSR-only API*: Complicates Ansible playbooks and Terraform configurations that expect a turnkey certificate + key + fullchain response.

---

## 4. Mobile Device Trust Onboarding (Android & iOS/iPadOS)

- **Decision**: Provide a dedicated `/enroll` onboarding web page and download endpoints:
  - `GET /enroll/ios.mobileconfig` (and `/api/v1/enroll/ios.mobileconfig`): Generates an Apple Configuration Profile XML Plist via Python `plistlib` with `Content-Type: application/x-apple-aspen-config`, embedding the Root CA (`com.apple.security.root`) and all active Intermediate CAs (`com.apple.security.pkcs1`) as DER-decoded `PayloadContent` entries.
  - `GET /enroll/android/<ca_id>.crt` (and `/api/v1/enroll/android/<ca_id>.crt`): Serves DER or PEM CA certificates (`root.crt`, `<int-slug>.crt`, or `bundle.crt`) with `Content-Type: application/x-x509-ca-cert`.
  - `GET /enroll/qr.svg`: Renders a self-contained SVG QR code encoding the `/enroll` URL using a pure-Python QR code generator (`lib/web/qrcode_svg.py`).
- **Rationale**:
  - iOS/iPadOS Safari automatically triggers the system Profile Installation prompt when receiving `application/x-apple-aspen-config`, installing the Root CA and all active Intermediate CAs in a single action.
  - Android Chrome/browsers automatically open the native Android Certificate Installer when receiving `application/x-x509-ca-cert`.
- **Alternatives Considered**:
  - *External QR code CDN or JavaScript library*: Fails in air-gapped or offline homelab LANs; pure-Python server-side SVG QR generation works completely offline.

---

## 5. Authentication Model (`HOMECA_API_TOKEN` / `--api-token`)

- **Decision**: Support token authentication configured via `--api-token <token>` or `HOMECA_API_TOKEN`.
  - When set, mutating endpoints (`POST /api/v1/...`, web form `POST` actions) and sensitive downloads (`artifact=key`, `artifact=p12`, and `include_key=true` / `key_pem` access) require a matching token supplied via `Authorization: Bearer <token>`, `X-API-Key: <token>`, or a session cookie set by `/login`.
  - Public endpoints (`GET /enroll*`, public CA `.crt` / `.mobileconfig` downloads, and `GET /api/v1/health`) remain accessible without authentication so mobile devices can onboard easily.
  - When `HOMECA_API_TOKEN` is unset, all endpoints operate without authentication for local/homelab convenience, and the server logs a `[WARN]` message if bound to a non-loopback address (`0.0.0.0`).
- **Rationale**: Matches Clarification Q1 (Option A), balancing zero-friction homelab usage, secure Ansible/Terraform token authentication, and frictionless mobile device onboarding.
- **Alternatives Considered**:
  - *Multi-user database with RBAC*: Unnecessary complexity for a home/homelab CA tool.

---

## 6. Docker Container Packaging with Mounted Workspace Volume

- **Decision**: Provide a root `Dockerfile` (based on `alpine:3.20` with `bash`, `openssl`, `jq`, `python3`, `util-linux-misc`/`flock`, `coreutils`) and `compose.yaml` mounting `${HOMECA_DIR:-./ca-workspace}:/var/lib/homeca`.
- **Rationale**:
  - Keeps image size minimal (< 65 MB), includes both the Bash CLI/TUI (`homeca`) and the Python web/API server (`homeca serve`), and shares `/var/lib/homeca` seamlessly with the host filesystem.
- **Alternatives Considered**:
  - *Separate containers for CLI and Web UI*: Unnecessary overhead when a single lightweight image provides both `homeca serve` and `docker exec -it homeca homeca tui`.
