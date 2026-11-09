---

description: "Actionable, dependency-ordered task list for HomeCA Certificate Authority & Lifecycle Management"
---

# Tasks: HomeCA Certificate Authority & Lifecycle Management

**Input**: Design documents from `/specs/001-ca-lifecycle-management/`

**Prerequisites**: [plan.md](./plan.md) (required), [spec.md](./spec.md) (required for user stories), [research.md](./research.md), [data-model.md](./data-model.md), [contracts/cli-contract.md](./contracts/cli-contract.md), [quickstart.md](./quickstart.md)

**Tests**: Included per Constitution Principle II (Test-First & Verification is NON-NEGOTIABLE). All story tests MUST be written and verified to fail before story implementation.

**Organization**: Tasks are grouped by user story (`US1` through `US4`) to enable independent implementation and testing of each increment.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies on incomplete tasks)
- **[Story]**: Which user story this task belongs to (`[US1]`, `[US2]`, `[US3]`, `[US4]`)
- Exact repository-relative file paths are included in every task description

## Path Conventions

- **Entrypoints**: `bin/homeca` (Bash), `bin/homeca.ps1` (PowerShell)
- **Libraries**: `lib/bash/*.sh`, `lib/ps1/*.ps1`
- **Templates**: `templates/*.cnf.tpl`
- **Automated Tests**: `tests/run-tests.sh`, `tests/Run-Tests.ps1`, `tests/unit/`, `tests/contract/`, `tests/integration/`

---

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: Initialize repository directory layout, ignore rules, and shared test runner scaffolding.

- [X] T001 Create project directory structure (`bin/`, `lib/bash/`, `lib/ps1/`, `templates/`, `tests/unit/`, `tests/contract/`, `tests/integration/`) and `.gitignore` (ignoring `ca-workspace/`, `*.key.pem`, `*.p12`, `*.pfx`) in `.gitignore`
- [X] T002 [P] Create TAP-compatible Bash test runner and assertion helpers in `tests/run-tests.sh` and `tests/test-helpers.sh`
- [X] T003 [P] Create PowerShell test runner and assertion helpers in `tests/Run-Tests.ps1` and `tests/Test-Helpers.ps1`

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Core OpenSSL configuration templates, workspace initialization, structured audit logging (`audit.jsonl`), inventory JSON helpers (`inventory.json`), and private key permission enforcement required by all user stories.

**⚠️ CRITICAL**: No user story work can begin until this phase is complete.

- [X] T004 [P] Create parameterized Root CA OpenSSL configuration template in `templates/root-openssl.cnf.tpl`
- [X] T005 [P] Create parameterized Intermediate CA OpenSSL configuration template (supporting `pathlen` parameterization) in `templates/intermediate-openssl.cnf.tpl`
- [X] T006 [P] Create parameterized End-Entity Leaf X.509 v3 extension template (`server`, `client`, `both` profiles and SAN entries) in `templates/leaf-ext.cnf.tpl`
- [X] T007 Implement Bash common utilities (workspace initialization, `0700`/`0600` permission enforcement, `audit.jsonl` writer, `inventory.json` atomic reader/writer, ISO-8601 UTC date helpers, and exit code handlers) in `lib/bash/common.sh`
- [X] T008 [P] Implement PowerShell common utilities (workspace initialization, restrictive file ACL helper, `audit.jsonl` writer, `inventory.json` reader/writer, and exit code handlers) in `lib/ps1/Common.ps1`
- [X] T009 Implement Bash OpenSSL template rendering engine (`render_root_config`, `render_intermediate_config`, `render_leaf_ext`) in `lib/bash/config.sh`
- [X] T010 [P] Implement PowerShell OpenSSL template rendering engine in `lib/ps1/Config.ps1`
- [X] T011 Write foundational unit tests for OpenSSL config rendering, private key permission enforcement, and `audit.jsonl` logging in `tests/unit/test_foundation.sh`

**Checkpoint**: Foundation ready — OpenSSL config templates, workspace state helpers, and audit logging are verified.

---

## Phase 3: User Story 1 - Bootstrap Root and Intermediate CA Foundation (Priority: P1) 🎯 MVP

**Goal**: Enable administrators to initialize a Root CA without manual config editing, create multiple Intermediate Signing CAs in **parallel** or in **series (chained)** with configurable `pathlen` (`0` default), and execute the two-step air-gapped Root CA CSR export/sign/import workflow.

**Independent Test**: Run `root init` and `intermediate init` to create a Root CA, two parallel Intermediate CAs (`pathlen:0` and `pathlen:1`), a series subordinate Intermediate CA under the `pathlen:1` intermediate, and an air-gapped `--offline-csr` intermediate, then verify all generated certificate chains with `openssl verify`.

### Tests for User Story 1 ⚠️

> **NOTE: Write these tests FIRST and verify they FAIL before implementing User Story 1**

- [X] T012 [P] [US1] Write CLI contract tests for `root init`, `root sign-intermediate`, `root crl`, `intermediate init`, `intermediate import-cert`, and `intermediate list` (including exit codes `2`, `3`, `4`) in `tests/contract/test_us1_ca_foundation_cli.sh`
- [X] T013 [P] [US1] Write integration tests for Root CA bootstrap, parallel intermediates, series (chained) intermediates (`pathlen` enforcement), and two-step air-gapped CSR signing in `tests/integration/test_us1_ca_foundation.sh`

### Implementation for User Story 1

- [X] T014 [US1] Implement Bash Root CA lifecycle operations (`root_init`, `root_sign_intermediate`, `root_gen_crl`, and `ca-meta.json` generation) in `lib/bash/root.sh`
- [X] T015 [US1] Implement Bash Intermediate CA lifecycle operations (`intermediate_init` for parallel and series topologies, `pathlen` validation, `--offline-csr` export, `intermediate_import_cert`, `chain.pem` / `root-chain.pem` assembly, and `intermediate_list`) in `lib/bash/intermediate.sh`
- [X] T016 [US1] Wire `root` and `intermediate` CLI subcommands and global flags (`--dir`, `--non-interactive`, `--passphrase-file`, `--json`) in `bin/homeca`
- [X] T017 [P] [US1] Implement PowerShell Root CA lifecycle operations (`Initialize-HomeCaRoot`, `Sign-HomeCaIntermediateCsr`, `Update-HomeCaRootCrl`) in `lib/ps1/Root.ps1`
- [X] T018 [P] [US1] Implement PowerShell Intermediate CA lifecycle operations (`Initialize-HomeCaIntermediate`, `Import-HomeCaIntermediateCert`, `Get-HomeCaIntermediateList`) in `lib/ps1/Intermediate.ps1`
- [X] T019 [US1] Wire `root` and `intermediate` CLI subcommands and global flags in `bin/homeca.ps1`

**Checkpoint**: User Story 1 is complete and independently testable — Root CA and parallel/series/air-gapped Intermediate CAs can be initialized and verified.

---

## Phase 4: User Story 2 - Issue End-Entity Certificates with Full-Chain Export (Priority: P1)

**Goal**: Enable administrators to issue server, client, or dual-purpose leaf certificates with Subject Alternative Names (`DNS:` and `IP:`) signed by any active Intermediate CA, with single-step or on-demand export of ordered PEM full-chain bundles (`fullchain.pem`, `fullchain-root.pem`) and optional PKCS#12 (`.p12`/`.pfx`) archives.

**Independent Test**: Issue leaf certificates with SANs under both a parallel Intermediate CA and a series subordinate Intermediate CA with `--full-chain` and `--pkcs12`, then verify X.509 SAN extensions, key permissions (`0600`), PKCS#12 readability, and full-chain cryptographic verification via `openssl verify`.

### Tests for User Story 2 ⚠️

> **NOTE: Write these tests FIRST and verify they FAIL before implementing User Story 2**

- [X] T020 [P] [US2] Write CLI contract tests for `cert create` and `cert export-chain` (SAN validation, expired/inactive CA rejection, validity bound checks) in `tests/contract/test_us2_cert_issuance_cli.sh`
- [X] T021 [P] [US2] Write integration tests for leaf certificate issuance (`server`, `client`, `both` profiles), full-chain PEM assembly across parallel and multi-tier series CAs, and PKCS#12 (`.p12`) export in `tests/integration/test_us2_cert_issuance.sh`

### Implementation for User Story 2

- [X] T022 [US2] Implement Bash leaf certificate creation, SAN & validity validation against issuing Intermediate CA, full-chain bundle assembly (`fullchain.pem` and `fullchain-root.pem`), and PKCS#12 export (`cert_create`, `cert_export_chain`) in `lib/bash/cert.sh`
- [X] T023 [US2] Wire `cert create` and `cert export-chain` subcommands and flags (`--ca`, `--cn`, `--san`, `--profile`, `--days`, `--full-chain`, `--include-root`, `--pkcs12`, `--out-dir`) in `bin/homeca`
- [X] T024 [P] [US2] Implement PowerShell leaf certificate creation, full-chain PEM assembly, and PKCS#12 export (`New-HomeCaCertificate`, `Export-HomeCaCertificateChain`) in `lib/ps1/Cert.ps1`
- [X] T025 [US2] Wire `cert create` and `cert export-chain` subcommands and flags in `bin/homeca.ps1`

**Checkpoint**: User Stories 1 and 2 are complete — full CA hierarchies can issue verified leaf certificates and export full chains and PKCS#12 bundles.

---

## Phase 5: User Story 3 - Track Certificate Inventory, Expiration, and Renewals (Priority: P2)

**Goal**: Provide unified visibility into issued certificates across all Intermediate CAs (`Active`, `ExpiringSoon`, `Expired`, `Revoked`), flag certificates within a configurable expiration window (default 30 days), renew expiring certificates in a single command without re-entering subject/SAN metadata (rotating keys by default or reusing via `--reuse-key`, keeping old certs active unless `--revoke-old`), and revoke compromised/superseded certificates with CRL updates.

**Independent Test**: Issue certificates with short and standard validity windows, run `renew status --expiring-within 30` and `cert list`, execute `cert renew` (both default key rotation and `--reuse-key`), and execute `cert revoke` followed by `openssl verify -crl_check`.

### Tests for User Story 3 ⚠️

> **NOTE: Write these tests FIRST and verify they FAIL before implementing User Story 3**

- [X] T026 [P] [US3] Write CLI contract tests for `cert list`, `renew status`, `cert renew`, and `cert revoke` in `tests/contract/test_us3_renewal_lifecycle_cli.sh`
- [X] T027 [P] [US3] Write integration tests for expiration threshold detection, single-command renewal (key rotation vs `--reuse-key`, lineage fields `replaces_serial`/`replaced_by_serial`, `--revoke-old`), and CRL revocation enforcement in `tests/integration/test_us3_renewal_lifecycle.sh`

### Implementation for User Story 3

- [X] T028 [US3] Implement Bash certificate revocation and Intermediate CRL regeneration (`cert_revoke`, `intermediate_gen_crl`) in `lib/bash/cert.sh`
- [X] T029 [US3] Implement Bash inventory inspection, expiration threshold evaluation (`Active`, `ExpiringSoon`, `Expired`, `Revoked`), and single-step certificate renewal (`renew_status`, `cert_list`, `cert_renew`) in `lib/bash/renew.sh`
- [X] T030 [US3] Wire `cert list`, `cert renew`, `cert revoke`, and `renew status` subcommands in `bin/homeca`
- [X] T031 [P] [US3] Implement PowerShell certificate revocation (`Revoke-HomeCaCertificate`), inventory status calculation (`Get-HomeCaRenewalStatus`), and renewal workflow (`Invoke-HomeCaCertificateRenewal`) in `lib/ps1/Cert.ps1` and `lib/ps1/Renew.ps1`
- [X] T032 [US3] Wire `cert list`, `cert renew`, `cert revoke`, and `renew status` subcommands in `bin/homeca.ps1`

**Checkpoint**: User Stories 1, 2, and 3 are complete — full certificate lifecycle tracking, renewal, and revocation are functional.

---

## Phase 6: User Story 4 - Dual-Mode Experience: Command-Line Flags and Interactive Terminal UI (Priority: P3)

**Goal**: Provide an interactive Terminal User Interface (TUI) launched when invoked with no arguments or `tui`/`--tui`, plus interactive prompt-assist when required flags are omitted on a TTY, utilizing `gum` when installed and falling back gracefully to native Bash/PowerShell menus when `gum` is absent or `--no-gum` is passed.

**Independent Test**: Verify that `--non-interactive` (or non-TTY stdin) fails fast with exit code `2` on missing arguments, while `homeca tui` and `homeca --no-gum tui` render guided workflows for CA initialization, intermediate selection, certificate creation, chain export, and renewal management.

### Tests for User Story 4 ⚠️

> **NOTE: Write these tests FIRST and verify they FAIL before implementing User Story 4**

- [X] T033 [P] [US4] Write contract and integration tests for CLI/TUI mode switching, `--non-interactive` fail-fast enforcement, `--no-gum` native fallback prompts, and guided TUI menu flows in `tests/integration/test_us4_tui_and_modes.sh`

### Implementation for User Story 4

- [X] T034 [US4] Implement Bash interactive UI adapter (`ui_choose`, `ui_input`, `ui_confirm`, `ui_table`, `ui_banner` with `gum` detection and native Bash `select`/`read` fallback) and guided TUI menu workflows in `lib/bash/ui.sh`
- [X] T035 [US4] Integrate automatic TUI launch (no args / `tui` / `--tui`), TTY missing-argument prompt-assist, and `--no-gum` / `--non-interactive` mode switching in `bin/homeca`
- [X] T036 [P] [US4] Implement PowerShell interactive UI adapter (`gum` detection with native PowerShell console menu/prompt fallback) and guided TUI menu workflows in `lib/ps1/Ui.ps1`
- [X] T037 [US4] Integrate TUI launch, TTY prompt-assist, and `--no-gum` / `--non-interactive` mode switching in `bin/homeca.ps1`

**Checkpoint**: All 4 User Stories are complete — both non-interactive CLI automation and interactive TUI modes work across Bash and PowerShell.

---

## Phase 7: Polish & Cross-Cutting Concerns

**Purpose**: Cross-platform workspace compatibility verification, user documentation, and end-to-end quickstart validation.

- [X] T038 [P] Write cross-shell workspace compatibility tests verifying `inventory.json`, `ca-meta.json`, and `audit.jsonl` interoperability between `bin/homeca` and `bin/homeca.ps1` in `tests/integration/test_cross_platform_workspace.sh` and `tests/Run-Tests.ps1`
- [X] T039 [P] Create comprehensive `README.md` covering installation, CLI reference, TUI usage (`gum` and native modes), parallel vs. series intermediates, air-gapped Root CA workflow, and renewal management in `README.md`
- [X] T040 Execute full automated test suites (`tests/run-tests.sh` and `tests/Run-Tests.ps1`) and end-to-end validation scenarios from `specs/001-ca-lifecycle-management/quickstart.md`

---

## Dependencies & Execution Order

### Phase Dependencies

- **Phase 1: Setup (`T001`–`T003`)**: No dependencies — can start immediately.
- **Phase 2: Foundational (`T004`–`T011`)**: Depends on Phase 1 completion — **BLOCKS all user stories**.
- **Phase 3: User Story 1 (`T012`–`T019`, P1 🎯 MVP)**: Depends on Phase 2 completion. Establishes Root CA and Intermediate CA foundation.
- **Phase 4: User Story 2 (`T020`–`T025`, P1)**: Depends on Phase 3 (`US1`) for active Intermediate CAs to sign leaf certificates.
- **Phase 5: User Story 3 (`T026`–`T032`, P2)**: Depends on Phase 4 (`US2`) for issued leaf certificates in `inventory.json` to inspect, renew, and revoke.
- **Phase 6: User Story 4 (`T033`–`T037`, P3)**: Depends on Phases 3–5 (`US1`–`US3`) to wrap all lifecycle operations in the interactive TUI and prompt-assist layer.
- **Phase 7: Polish (`T038`–`T040`)**: Depends on Phases 3–6 completion.

### Within Each User Story

1. **Tests First (Mandatory TDD per Constitution Principle II)**: Contract and integration tests (`T012`–`T013`, `T020`–`T021`, `T026`–`T027`, `T033`) MUST be written and verified to fail before implementing the corresponding library modules.
2. **Core Library Modules**: Implement `lib/bash/*.sh` and `lib/ps1/*.ps1` functions.
3. **CLI Entrypoint Wiring**: Wire subcommands and flags in `bin/homeca` and `bin/homeca.ps1`.
4. **Verification**: Run `tests/run-tests.sh` to verify all story tests pass before advancing to the next phase.

### Parallel Opportunities

- **Setup**: `T002` (`tests/run-tests.sh`) and `T003` (`tests/Run-Tests.ps1`) can run in parallel.
- **Foundational**: OpenSSL templates `T004`, `T005`, `T006` can be created in parallel; Bash (`T007`, `T009`) and PowerShell (`T008`, `T010`) foundational libraries can be developed in parallel.
- **Within User Stories**:
  - Contract and integration test files marked `[P]` can be authored in parallel.
  - Bash (`lib/bash/*.sh`) and PowerShell (`lib/ps1/*.ps1`) implementations operate on separate files and can be developed in parallel within each story phase.

---

## Parallel Example: User Story 1

```bash
# 1. Write User Story 1 tests in parallel:
Task T012: "Write CLI contract tests in tests/contract/test_us1_ca_foundation_cli.sh"
Task T013: "Write integration tests in tests/integration/test_us1_ca_foundation.sh"

# 2. Implement Bash and PowerShell CA modules in parallel:
Task T014/T015: "Implement Bash Root & Intermediate CA operations in lib/bash/root.sh and lib/bash/intermediate.sh"
Task T017/T018: "Implement PowerShell Root & Intermediate CA operations in lib/ps1/Root.ps1 and lib/ps1/Intermediate.ps1"
```

---

## Implementation Strategy

### MVP First (User Story 1 + User Story 2 Core PKI)

1. Complete **Phase 1: Setup** (`T001`–`T003`)
2. Complete **Phase 2: Foundational** (`T004`–`T011`)
3. Complete **Phase 3: User Story 1** (`T012`–`T019`) — **Validate Root + Parallel/Series/Air-Gapped Intermediate CA foundation**
4. Complete **Phase 4: User Story 2** (`T020`–`T025`) — **Validate Leaf Certificate Issuance + Full-Chain & PKCS#12 Export**

### Incremental Delivery

1. **Increment 1 (US1)**: Automated Root & Parallel/Series Intermediate CA Foundation
2. **Increment 2 (US2)**: End-Entity Certificate Issuance with SANs, Full-Chain PEM, and PKCS#12 Export
3. **Increment 3 (US3)**: Inventory Inspection, Expiration Warnings, Single-Command Renewal, and Revocation
4. **Increment 4 (US4)**: Interactive TUI (`gum` + native fallback) and TTY Prompt-Assist
5. **Increment 5 (Polish)**: Cross-shell compatibility verification, documentation, and full quickstart validation
