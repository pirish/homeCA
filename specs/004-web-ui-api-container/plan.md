# Implementation Plan: Web Application, Automation API, Mobile Onboarding & Container Deployment

**Branch**: `004-web-ui-api-container` | **Date**: 2026-11-12 | **Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `/specs/004-web-ui-api-container/spec.md`

## Summary

Extend HomeCA with a lightweight, zero-external-dependency **Python 3 web application and REST API server** (`lib/web/server.py` and `lib/web/qrcode_svg.py`), launchable via `homeca serve` / `homeca.ps1 serve` or as a **Docker container** (`Dockerfile` and `compose.yaml`) with `$HOMECA_DIR` mounted as a persistent volume. While keeping the CLI and TUI as the primary management interfaces and single cryptographic engine, the server provides:
1. A **Web Dashboard** (`GET /`) listing all Root/Intermediate CAs and issued leaf certificates with live expiration indicators (`Active`, `ExpiringSoon`, `Expired`, `Revoked`, `PendingCSR`), artifact download links (`.crt.pem`, `fullchain.pem`, `fullchain-root.pem`, `.p12`, Java truststores), and web forms to request leaf or intermediate certificates.
2. A **Programmatic Automation API** (`/api/v1/...`) for Ansible, Terraform, and CI/CD pipelines with idempotent `ensure` semantics (`POST /api/v1/certs`) returning inline `cert_pem`, `chain_pem`, `fullchain_pem`, `fullchain_root_pem`, and `key_pem` alongside certificate metadata.
3. A **Mobile Device Trust Onboarding Endpoint** (`/enroll`) serving a unified Apple Configuration Profile (`.mobileconfig`, `application/x-apple-aspen-config`) bundling the Root CA and active Intermediate CAs for iOS/iPadOS/macOS, individual and combined `.crt` downloads (`application/x-x509-ca-cert`) for Android, and a self-contained SVG QR code (`/enroll/qr.svg`).
4. **Workspace File Locking** (`$HOMECA_DIR/.homeca.lock`) and configurable token authentication (`HOMECA_API_TOKEN` / `--api-token`).

## Technical Context

**Language/Version**: Python 3.9+ (3.13.2 on host; standard library only) + Bash 5.x (`bin/homeca`, `lib/bash/*.sh`) + PowerShell 7+ (`bin/homeca.ps1`, `lib/ps1/*.ps1`)

**Primary Dependencies**: Python 3 standard library (`http.server`, `urllib.parse`, `json`, `plistlib`, `hmac`, `fcntl`, `subprocess`, `uuid`, `base64`, `html`), `openssl` (>= 3.0), `jq` (>= 1.6), `docker` / `docker compose` (optional container runtime)

**Storage**: Shared filesystem workspace (`$HOMECA_DIR`, mounted at `/var/lib/homeca` in Docker) coordinated via `$HOMECA_DIR/.homeca.lock`

**Testing**: Automated TAP-compatible test runner (`tests/run-tests.sh` and `tests/Run-Tests.ps1`) with unit, contract, and live HTTP integration suites

**Target Platform**: Linux (host & Alpine/Debian Docker container), macOS, Windows (PowerShell `homeca.ps1 serve`), plus iOS/iPadOS and Android client browsers

**Project Type**: Cross-platform PKI CLI/TUI toolkit + Python Web UI / REST API server + Docker container

**Performance Goals**: Web pages and read API endpoints respond in < 100ms; certificate issuance/ensure API calls complete in < 2 seconds

**Constraints**: Zero external PyPI package dependencies; CLI and TUI remain the authoritative implementation of all CA operations; offline Root CA isolation strictly enforced

**Scale/Scope**: Homelab and enterprise internal PKI (1 Root CA, 1–20 Intermediate CAs, 10–5,000 leaf certificates)

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle / Constraint | Pre-Research Gate | Post-Design Gate | Justification |
| :--- | :---: | :---: | :--- |
| **I. Simplicity & Automation** | ✅ PASS | ✅ PASS | Uses Python 3's standard library (`http.server`, `plistlib`, `json`, `fcntl`, `subprocess`) with zero external PyPI packages (`pip`) and exposes declarative idempotent API endpoints for Ansible/Terraform plus `Dockerfile`/`compose.yaml`. |
| **II. Test-First & Verification (NON-NEGOTIABLE)** | ✅ PASS | ✅ PASS | Unit tests (`.mobileconfig` XML plist generation, SVG QR code generation, auth token validation), CLI/API contract tests, and live HTTP integration tests (`US1`–`US4`) will be written and verified to fail prior to implementation. |
| **III. Auditability & Observability** | ✅ PASS | ✅ PASS | All mutating web/API operations delegate to `bin/homeca` and record structured events in `$HOMECA_DIR/audit.jsonl`, supplemented by `web.serve.start` and `api.auth.failed` events. |
| **IV. Offline/Air-Gapped Root CA Support** | ✅ PASS | ✅ PASS | Requesting an Intermediate CA via web/API when the Root CA private key is offloaded (`offline-media` or `hardware`) supports `offline_csr: true` (`PendingCSR`) and rejects online Root signing with `409 Conflict`. |
| **Private Key Protection** | ✅ PASS | ✅ PASS | Private key and `.p12` endpoints require token authentication when `HOMECA_API_TOKEN` is set; `/enroll` only serves public CA certificates; private key files on disk retain `0600` permissions. |

## Project Structure

### Documentation (this feature)

```text
specs/004-web-ui-api-container/
├── plan.md                          # This file (/speckit-plan command output)
├── research.md                      # Phase 0 output (/speckit-plan command)
├── data-model.md                    # Phase 1 output (/speckit-plan command)
├── quickstart.md                    # Phase 1 output (/speckit-plan command)
├── contracts/
│   └── cli-and-api-contract.md      # Phase 1 output (/speckit-plan command)
├── checklists/
│   └── requirements.md              # Spec quality checklist
└── tasks.md                         # Phase 2 output (/speckit-tasks command)
```

### Source Code (repository root)

```text
bin/
├── homeca                           # Primary Bash CLI entrypoint (adds `serve` subcommand)
└── homeca.ps1                       # Primary PowerShell CLI entrypoint (adds `serve` subcommand)

lib/
├── bash/
│   ├── common.sh                    # Shared workspace lock helper (`homeca_with_lock`) & utilities
│   ├── config.sh                    # OpenSSL config rendering
│   ├── hardware.sh                  # Hardware token helpers
│   ├── root.sh                      # Root CA operations
│   ├── intermediate.sh              # Intermediate CA operations
│   ├── cert.sh                      # Leaf certificate operations
│   ├── renew.sh                     # Renewal & status tracking
│   ├── trust.sh                     # OS trust & Java keystore operations
│   └── ui.sh                        # Interactive TUI (adds option to start Web UI / API server)
├── ps1/
│   ├── Common.ps1
│   ├── Config.ps1
│   ├── Hardware.ps1
│   ├── Root.ps1
│   ├── Intermediate.ps1
│   ├── Cert.ps1
│   ├── Renew.ps1
│   ├── Trust.ps1
│   └── Ui.ps1
└── web/
    ├── server.py                    # Python 3 HTTP server: Web Dashboard, /api/v1/* REST API, /enroll mobile onboarding
    └── qrcode_svg.py                # Pure-Python SVG QR code generator for mobile onboarding

Dockerfile                           # Container image definition (Alpine + bash, openssl, jq, python3)
compose.yaml                         # Docker Compose configuration mounting $HOMECA_DIR to /var/lib/homeca
.dockerignore                        # Excludes local test workspaces and git metadata from Docker build context

tests/
├── run-tests.sh
├── Run-Tests.ps1
├── unit/
│   └── test_004_web_and_mobile_unit.sh
├── contract/
│   └── test_004_web_and_api_contract.sh
└── integration/
    ├── test_004_us1_web_dashboard.sh
    ├── test_004_us2_automation_api.sh
    ├── test_004_us3_mobile_onboarding.sh
    └── test_004_us4_container_and_coexistence.sh
```

**Structure Decision**: Extends the existing `bin/` and `lib/` layout with a dedicated `lib/web/` Python 3 module (`server.py` and `qrcode_svg.py`) plus root-level `Dockerfile`, `compose.yaml`, and `.dockerignore` for container packaging.

## Complexity Tracking

> No Constitution Check violations exist.
