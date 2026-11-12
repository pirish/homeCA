---

description: "Actionable, dependency-ordered task list for Web Application, Automation API, Mobile Onboarding & Container Deployment"
---

# Tasks: Web Application, Automation API, Mobile Onboarding & Container Deployment

**Input**: Design documents from `/specs/004-web-ui-api-container/`

**Prerequisites**: [plan.md](./plan.md) (required), [spec.md](./spec.md) (required for user stories), [research.md](./research.md), [data-model.md](./data-model.md), [contracts/cli-and-api-contract.md](./contracts/cli-and-api-contract.md), [quickstart.md](./quickstart.md)

**Tests**: Included per Constitution Principle II (Test-First & Verification is NON-NEGOTIABLE). All story tests MUST be written and verified to fail before story implementation.

**Organization**: Tasks are grouped by user story (`US1` through `US4`) to enable independent implementation and testing of each increment.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies on incomplete tasks)
- **[Story]**: Which user story this task belongs to (`[US1]`, `[US2]`, `[US3]`, `[US4]`)
- Exact repository-relative file paths are included in every task description

## Path Conventions

- **Entrypoints**: `bin/homeca` (Bash), `bin/homeca.ps1` (PowerShell)
- **Libraries**: `lib/bash/*.sh`, `lib/ps1/*.ps1`, `lib/web/*.py`
- **Container Packaging**: `Dockerfile`, `compose.yaml`, `.dockerignore`
- **Automated Tests**: `tests/run-tests.sh`, `tests/Run-Tests.ps1`, `tests/unit/`, `tests/contract/`, `tests/integration/`

---

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: Update ignore rules for workspace locks and create the `lib/web/` Python 3 module scaffolds.

- [X] T001 Update `.gitignore` to ignore `.homeca.lock` and temporary server PID/log files in `.gitignore`
- [X] T002 [P] Create `lib/web/server.py` and `lib/web/qrcode_svg.py` Python 3 module scaffolds in `lib/web/server.py` and `lib/web/qrcode_svg.py`

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Core workspace locking (`$HOMECA_DIR/.homeca.lock`), pure-Python SVG QR code generation, Apple `.mobileconfig` XML Plist builder, workspace reader/CLI runner, and constant-time token authentication helper.

**⚠️ CRITICAL**: No user story work can begin until this phase is complete.

- [X] T003 Add workspace concurrency lock helper (`homeca_with_lock` using `$HOMECA_DIR/.homeca.lock`) in `lib/bash/common.sh` and `lib/ps1/Common.ps1`
- [X] T004 [P] Implement pure-Python SVG QR code generator (`generate_qr_svg`) in `lib/web/qrcode_svg.py`
- [X] T005 Implement Python workspace reader, exclusive lock wrapper, CLI command runner, token authentication helper (`verify_auth_token`), and Apple `.mobileconfig` XML Plist builder (`build_apple_mobileconfig`) in `lib/web/server.py`
- [X] T006 Write foundational unit tests for SVG QR code generation, `.mobileconfig` XML Plist generation, workspace lock helper, and constant-time token verification in `tests/unit/test_004_web_and_mobile_unit.sh`

**Checkpoint**: Foundation ready — workspace locking, QR SVG generator, `.mobileconfig` builder, and token auth helpers are verified.

---

## Phase 3: User Story 1 - Web Dashboard for Certificate Inventory, Downloads, and Certificate Issuance (Priority: P1) 🎯 MVP

**Goal**: Provide a browser-accessible Web Dashboard (`GET /`) that lists all Root/Intermediate CAs and issued leaf certificates with live expiration statuses (`Active`, `ExpiringSoon`, `Expired`, `Revoked`, `PendingCSR`), serves certificate/chain/bundle downloads (`.crt.pem`, `fullchain.pem`, `fullchain-root.pem`, `.p12`, Java truststore), and provides forms to issue/renew/revoke leaf certificates and create Intermediate CAs.

**Independent Test**: Start `homeca serve` against a test workspace, query `GET /` and download routes, submit web form requests to issue leaf and intermediate certificates, and verify that all changes persist in `inventory.json` and `audit.jsonl`.

### Tests for User Story 1 ⚠️

> **NOTE: Write these tests FIRST and verify they FAIL before implementing User Story 1**

- [X] T007 [P] [US1] Write CLI and HTTP contract tests for `homeca serve` argument validation (`--port` validation, unknown flags) and Web Dashboard endpoints (`GET /`, `GET /api/v1/health`, form actions) in `tests/contract/test_004_web_and_api_contract.sh`
- [X] T008 [P] [US1] Write integration tests for the Web Dashboard (`GET /` listing Root/Intermediate CAs and leaf certificates with expiration statuses, artifact downloads `.crt.pem`, `fullchain.pem`, `fullchain-root.pem`, `.p12`, Java truststore, and web form requests for leaf and intermediate certificates including `PendingCSR`) in `tests/integration/test_004_us1_web_dashboard.sh`

### Implementation for User Story 1

- [X] T009 [US1] Implement Web Dashboard HTML rendering (`GET /`, `POST /login`), web form handlers (`POST /actions/root-init`, `POST /actions/cert-create`, `POST /actions/cert-renew`, `POST /actions/cert-revoke`, `POST /actions/intermediate-create`), and artifact download routes in `lib/web/server.py`
- [X] T010 [US1] Wire `serve` subcommand (`--host`, `--port`, `--api-token`) in `bin/homeca` and `bin/homeca.ps1`
- [X] T011 [US1] Add interactive TUI option to launch the Web Application & API Server (`serve`) in `lib/bash/ui.sh` and `lib/ps1/Ui.ps1`

**Checkpoint**: User Story 1 is complete and independently testable — the Web Dashboard lists inventory, serves downloads, and issues/renews/revokes certificates.

---

## Phase 4: User Story 2 - Programmatic REST API for Infrastructure Automation (Ansible, Terraform, CI/CD) (Priority: P1)

**Goal**: Expose a versioned REST/JSON API (`/api/v1/...`) allowing Ansible, Terraform, and CI/CD tools to query CAs and certificate inventory/expiration, idempotently request or renew leaf certificates (`ensure: true` returning inline `cert_pem`, `chain_pem`, `fullchain_pem`, `fullchain_root_pem`, and `key_pem`), create Intermediate CAs, revoke certificates, and download individual artifacts with token authentication enforcement.

**Independent Test**: Issue HTTP JSON requests against `/api/v1/cas`, `/api/v1/certs`, `/api/v1/renew/status`, `POST /api/v1/certs` (verifying `"created"`, `"existing"`, and `"renewed"` idempotent responses), `POST /api/v1/intermediates`, and `POST /api/v1/certs/<ca>/<name>/revoke`, verifying authentication enforcement (`401`) and inline PEM bundles.

### Tests for User Story 2 ⚠️

> **NOTE: Write these tests FIRST and verify they FAIL before implementing User Story 2**

- [X] T012 [P] [US2] Add REST API contract tests (`GET /api/v1/cas`, `GET /api/v1/certs`, `GET /api/v1/renew/status`, `POST /api/v1/root/init`, `POST /api/v1/certs`, `POST /api/v1/intermediates`, `GET/POST /api/v1/trust/java-keystore`, `401 Unauthorized` when `HOMECA_API_TOKEN` is set, and `409 Conflict` when Root CA is offline without `offline_csr`) in `tests/contract/test_004_web_and_api_contract.sh`
- [X] T013 [P] [US2] Write integration tests for the Automation REST API (idempotent `POST /api/v1/certs` with `ensure: true` returning `"created"`, `"existing"`, and `"renewed"` when within `renew_within_days`, inline PEM bundle verification, renew/revoke API endpoints, and audit logging) in `tests/integration/test_004_us2_automation_api.sh`

### Implementation for User Story 2

- [X] T014 [US2] Implement `/api/v1/root/init`, `/api/v1/cas`, `/api/v1/certs`, `/api/v1/renew/status`, idempotent `POST /api/v1/certs` (`ensure` + `renew_within_days` + inline `cert_pem`/`chain_pem`/`fullchain_pem`/`fullchain_root_pem`/`key_pem`), `POST /api/v1/certs/<ca>/<name>/renew`, `POST /api/v1/certs/<ca>/<name>/revoke`, `POST /api/v1/intermediates`, `GET/POST /api/v1/trust/java-keystore`, and `/api/v1/.../download` in `lib/web/server.py`

**Checkpoint**: User Stories 1 and 2 are complete — both the Web Dashboard and the Ansible/Terraform REST API are independently verified.

---

## Phase 5: User Story 3 - Mobile Device (Android & iOS/iPadOS) Trust Onboarding Endpoint (Priority: P2)

**Goal**: Provide a dedicated `/enroll` device onboarding endpoint serving a unified Apple Configuration Profile (`/enroll/ios.mobileconfig` with `Content-Type: application/x-apple-aspen-config` bundling Root CA + active Intermediate CAs), Android CA certificate downloads (`/enroll/android/<ca_id>.crt` with `Content-Type: application/x-x509-ca-cert`), and a scannable SVG QR code (`/enroll/qr.svg`).

**Independent Test**: Query `/enroll`, `/enroll/ios.mobileconfig`, `/enroll/android/root.crt`, `/enroll/android/<int>.crt`, and `/enroll/qr.svg`, verifying MIME headers, valid Apple XML Plist structure with embedded DER certificates, and public accessibility even when `HOMECA_API_TOKEN` is configured.

### Tests for User Story 3 ⚠️

> **NOTE: Write these tests FIRST and verify they FAIL before implementing User Story 3**

- [X] T015 [P] [US3] Add contract tests for `/enroll`, `/enroll/ios.mobileconfig`, `/enroll/android/<ca_id>.crt`, and `/enroll/qr.svg` (verifying `application/x-apple-aspen-config`, `application/x-x509-ca-cert`, `image/svg+xml`, and public unauthenticated access even when `HOMECA_API_TOKEN` is set) in `tests/contract/test_004_web_and_api_contract.sh`
- [X] T016 [P] [US3] Write integration tests for Mobile Device Onboarding (validating Apple `.mobileconfig` XML Plist structure and embedded DER certificates for Root CA and active Intermediate CAs, Android `.crt` DER/PEM downloads, and SVG QR code payload) in `tests/integration/test_004_us3_mobile_onboarding.sh`

### Implementation for User Story 3

- [X] T017 [US3] Implement `/enroll` onboarding HTML page, `/enroll/ios.mobileconfig` (`application/x-apple-aspen-config`), `/enroll/android/<ca_id>.crt` (`application/x-x509-ca-cert`), and `/enroll/qr.svg` (`image/svg+xml`) endpoints in `lib/web/server.py`

**Checkpoint**: User Stories 1, 2, and 3 are complete — Web Dashboard, Automation API, and Android/iOS Mobile Onboarding are verified.

---

## Phase 6: User Story 4 - Containerized Deployment with Mounted Workspace Volume & CLI/TUI Coexistence (Priority: P2)

**Goal**: Package the HomeCA web application, API, and CLI into a Docker container (`Dockerfile` and `compose.yaml`) with `$HOMECA_DIR` mounted as a volume (`/var/lib/homeca`), and ensure concurrent CLI/TUI and Web/API operations coexist safely without workspace corruption.

**Independent Test**: Validate `Dockerfile` and `compose.yaml` configuration and run concurrent CLI and HTTP API certificate issuance operations against a shared `$HOMECA_DIR` workspace, verifying zero lost serials or corrupted JSON/JSONL files.

### Tests for User Story 4 ⚠️

> **NOTE: Write these tests FIRST and verify they FAIL before implementing User Story 4**

- [X] T018 [P] [US4] Write integration tests for Container packaging (`Dockerfile` and `compose.yaml` validation) and concurrent CLI/TUI + Web/API workspace coexistence in `tests/integration/test_004_us4_container_and_coexistence.sh`

### Implementation for User Story 4

- [X] T019 [P] [US4] Create `Dockerfile`, `compose.yaml`, and `.dockerignore` packaging the HomeCA CLI, TUI, and Python web/API server with `/var/lib/homeca` volume mount in `Dockerfile`, `compose.yaml`, and `.dockerignore`
- [X] T020 [US4] Enforce `$HOMECA_DIR/.homeca.lock` acquisition across mutating CLI operations in `bin/homeca` and `bin/homeca.ps1`

**Checkpoint**: All 4 User Stories (`US1`–`US4`) are complete and independently verified.

---

## Phase 7: Polish & Cross-Cutting Concerns

**Purpose**: PowerShell test suite updates, cross-platform workspace verification, documentation updates, and end-to-end quickstart validation.

- [X] T021 [P] Extend PowerShell test suite and cross-platform workspace test to cover `serve` and `lib/web/server.py` in `tests/Run-Tests.ps1` and `tests/integration/test_cross_platform_workspace.sh`
- [X] T022 [P] Update `README.md` with documentation and examples for the Web Dashboard, Ansible/Terraform REST API, Android & iOS Mobile Onboarding, and Docker / Docker Compose deployment in `README.md`
- [X] T023 Execute full automated test suite (`tests/run-tests.sh`) and validate all scenarios from `specs/004-web-ui-api-container/quickstart.md`

---

## Dependencies & Execution Order

### Phase Dependencies

- **Phase 1: Setup (`T001`–`T002`)**: No dependencies — can start immediately.
- **Phase 2: Foundational (`T003`–`T006`)**: Depends on Phase 1 completion — **BLOCKS all user stories**.
- **Phase 3: User Story 1 (`T007`–`T011`, P1 🎯 MVP)**: Depends on Phase 2 completion. Delivers Web Dashboard & `homeca serve`.
- **Phase 4: User Story 2 (`T012`–`T014`, P1)**: Depends on Phase 2 completion. Delivers Ansible/Terraform REST API (`/api/v1/...`).
- **Phase 5: User Story 3 (`T015`–`T017`, P2)**: Depends on Phase 2 completion. Delivers Android & iOS Mobile Onboarding (`/enroll`).
- **Phase 6: User Story 4 (`T018`–`T020`, P2)**: Depends on Phase 2 completion. Delivers `Dockerfile`, `compose.yaml`, and CLI/Web lock coexistence.
- **Phase 7: Polish (`T021`–`T023`)**: Depends on Phases 3–6 completion.

---

## Parallel Example: User Story 1 & User Story 3

```bash
# Write contract and integration tests in parallel:
Task T007: "Write CLI and HTTP contract tests in tests/contract/test_004_web_and_api_contract.sh"
Task T008: "Write integration tests for Web Dashboard in tests/integration/test_004_us1_web_dashboard.sh"
Task T016: "Write integration tests for Mobile Device Onboarding in tests/integration/test_004_us3_mobile_onboarding.sh"
```

---

## Implementation Strategy

### MVP First (User Story 1 + User Story 2)

1. Complete **Phase 1: Setup** (`T001`–`T002`)
2. Complete **Phase 2: Foundational** (`T003`–`T006`)
3. Complete **Phase 3: User Story 1** (`T007`–`T011`) — **Validate Web Dashboard & `homeca serve`**
4. Complete **Phase 4: User Story 2** (`T012`–`T014`) — **Validate Ansible/Terraform REST API**
5. Complete **Phase 5: User Story 3** (`T015`–`T017`) — **Validate Android & iOS Mobile Onboarding**
6. Complete **Phase 6: User Story 4** (`T018`–`T020`) — **Validate Docker Container & Concurrent CLI/Web Coexistence**
7. Complete **Phase 7: Polish** (`T021`–`T023`) — **Run full regression and quickstart validation**
