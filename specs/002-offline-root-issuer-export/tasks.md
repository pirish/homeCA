---

description: "Actionable, dependency-ordered task list for Offline Root CA Storage & Intermediate Issuer Export"
---

# Tasks: Offline Root CA Storage & Intermediate Issuer Export

**Input**: Design documents from `/specs/002-offline-root-issuer-export/`

**Prerequisites**: [plan.md](./plan.md) (required), [spec.md](./spec.md) (required for user stories), [research.md](./research.md), [data-model.md](./data-model.md), [contracts/cli-contract.md](./contracts/cli-contract.md), [quickstart.md](./quickstart.md)

**Tests**: Included per Constitution Principle II (Test-First & Verification is NON-NEGOTIABLE). All story tests MUST be written and verified to fail before story implementation.

**Organization**: Tasks are grouped by user story (`US1` through `US3`) to enable independent implementation and testing of each increment.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies on incomplete tasks)
- **[Story]**: Which user story this task belongs to (`[US1]`, `[US2]`, `[US3]`)
- Exact repository-relative file paths are included in every task description

## Path Conventions

- **Entrypoints**: `bin/homeca` (Bash), `bin/homeca.ps1` (PowerShell)
- **Libraries**: `lib/bash/*.sh`, `lib/ps1/*.ps1`
- **Templates**: `templates/*.tpl`
- **Automated Tests**: `tests/run-tests.sh`, `tests/Run-Tests.ps1`, `tests/unit/`, `tests/contract/`, `tests/integration/`

---

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: Update ignore patterns for exported YAML manifests and create the Kubernetes `cert-manager` template scaffold.

- [X] T001 Update `.gitignore` to ignore exported `cert-manager-issuer.yaml` and `*-issuer.yaml` manifest files containing private keys in `.gitignore`
- [X] T002 [P] Create parameterized Kubernetes `cert-manager` Secret + ClusterIssuer/Issuer YAML template in `templates/cert-manager-issuer.yaml.tpl`

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Core exit code definitions (`EXIT_HARDWARE_UNAVAILABLE=5`), base64 encoding helpers, public key match verification helpers, and `cert-manager` YAML rendering functions in Bash and PowerShell.

**⚠️ CRITICAL**: No user story work can begin until this phase is complete.

- [X] T003 Extend Bash common utilities with `EXIT_HARDWARE_UNAVAILABLE=5`, single-line `homeca_base64_encode`, key-cert public key matching (`homeca_verify_key_matches_cert`), and unencrypted key export helper (`homeca_export_private_key`) in `lib/bash/common.sh`
- [X] T004 [P] Extend PowerShell common utilities with `EXIT_HARDWARE_UNAVAILABLE=5`, `ConvertTo-HomeCaBase64`, key-cert public key matching (`Test-HomeCaKeyMatchesCert`), and unencrypted key export helper (`Export-HomeCaPrivateKeyFile`) in `lib/ps1/Common.ps1`
- [X] T005 Implement Bash `render_cert_manager_manifest` template renderer (supporting `ClusterIssuer` and namespace-scoped `Issuer`) in `lib/bash/config.sh`
- [X] T006 [P] Implement PowerShell `Write-HomeCaCertManagerManifest` template renderer in `lib/ps1/Config.ps1`
- [X] T007 Write foundational unit tests for `render_cert_manager_manifest`, `homeca_base64_encode`, and `homeca_verify_key_matches_cert` in `tests/unit/test_002_manifest_and_hardware_unit.sh`

**Checkpoint**: Foundation ready — `cert-manager` YAML rendering, base64 encoding, and key-cert verification helpers are verified.

---

## Phase 3: User Story 1 - Export Intermediate CA Signing Bundle with Full Chain (Priority: P1) 🎯 MVP

**Goal**: Enable administrators to export an Intermediate Signing CA's certificate (`intermediate.crt.pem`), private key (`intermediate.key.pem`, unencrypted `0600` by default or encrypted via `--encrypt-key`), full upstream certificate chain (`fullchain.pem` including Root CA by default, or intermediate-only via `--exclude-root`), standalone Root CA certificate (`ca.crt.pem`), and optional `intermediate.p12` to an external directory for use by other certificate issuers.

**Independent Test**: Initialize a Root CA, a parallel Intermediate CA, and a series subordinate Intermediate CA, run `intermediate export --name <slug> --out-dir <dir>` (both default and `--exclude-root` / `--encrypt-key` / `--pkcs12`), and verify exported file permissions (`0600` on private keys), certificate count in `fullchain.pem`, and cryptographic chain validation via `openssl verify`.

### Tests for User Story 1 ⚠️

> **NOTE: Write these tests FIRST and verify they FAIL before implementing User Story 1**

- [X] T008 [P] [US1] Write CLI contract tests for `intermediate export` argument validation, inactive/unknown CA rejection (exit code `2`), and overwrite conflict protection without `--force` (exit code `3`) in `tests/contract/test_002_offline_and_export_cli.sh`
- [X] T009 [P] [US1] Write integration tests for Intermediate CA issuer bundle export (parallel and series full-chain ordering, `--exclude-root`, unencrypted `0600` default key vs `--encrypt-key`, and `--pkcs12`) in `tests/integration/test_002_us1_us2_intermediate_export.sh`

### Implementation for User Story 1

- [X] T010 [US1] Implement Bash `intermediate_export` issuer bundle export (`intermediate.crt.pem`, `intermediate.key.pem`, `fullchain.pem`, `ca.crt.pem`, `--exclude-root`, `--encrypt-key`, `--pkcs12`, `--force`, and `intermediate.export` audit logging) in `lib/bash/intermediate.sh`
- [X] T011 [US1] Wire `intermediate export` subcommand in `bin/homeca`
- [X] T012 [P] [US1] Implement PowerShell `Export-HomeCaIntermediate` issuer bundle export in `lib/ps1/Intermediate.ps1`
- [X] T013 [US1] Wire `intermediate export` subcommand in `bin/homeca.ps1`

**Checkpoint**: User Story 1 is complete and independently testable — Intermediate CA signing bundles with full chains can be exported for external issuers.

---

## Phase 4: User Story 2 - Export Kubernetes cert-manager Issuer Manifests (Priority: P1)

**Goal**: Enable administrators to export an Intermediate Signing CA directly as a Kubernetes `cert-manager` YAML manifest (`v1/Secret` of type `kubernetes.io/tls` with base64-encoded `tls.crt` full chain, `tls.key` unencrypted private key, and `ca.crt` Root CA, plus `cert-manager.io/v1` `ClusterIssuer` or namespace-scoped `Issuer`) with `0600` file permissions.

**Independent Test**: Run `intermediate export --name <slug> --cert-manager` with default and custom `--issuer-kind`, `--issuer-name`, `--secret-name`, and `--namespace` flags, then verify `0600` manifest permissions and decode `tls.crt`, `tls.key`, and `ca.crt` from the generated YAML to confirm exact byte-for-byte match with the Intermediate CA full chain, private key, and Root CA certificate.

### Tests for User Story 2 ⚠️

> **NOTE: Write these tests FIRST and verify they FAIL before implementing User Story 2**

- [X] T014 [P] [US2] Add CLI contract tests for `intermediate export --cert-manager` flag validation (`--issuer-kind` validation and `--manifest-out` conflict check) in `tests/contract/test_002_offline_and_export_cli.sh`
- [X] T015 [P] [US2] Add integration tests for `cert-manager` `ClusterIssuer` and `Issuer` YAML manifest generation, base64 payload decoding, passphrase-protected intermediate key decryption for `tls.key`, and `0600` file permissions in `tests/integration/test_002_us1_us2_intermediate_export.sh`

### Implementation for User Story 2

- [X] T016 [US2] Extend Bash `intermediate_export` to support `--cert-manager`, `--manifest-out` (both alongside `--out-dir` and as a standalone manifest export without `--out-dir`), `--issuer-kind`, `--issuer-name`, `--secret-name`, and `--namespace` with `0600` manifest permission enforcement in `lib/bash/intermediate.sh`
- [X] T017 [P] [US2] Extend PowerShell `Export-HomeCaIntermediate` to support `--cert-manager` and `--manifest-out` (both alongside `--out-dir` and standalone) with `0600` permission enforcement in `lib/ps1/Intermediate.ps1`
- [X] T018 [US2] Add interactive TUI workflow for "Export Intermediate CA for External Issuer / cert-manager" in `lib/bash/ui.sh`
- [X] T019 [P] [US2] Add interactive TUI workflow for Intermediate CA issuer and `cert-manager` export in `lib/ps1/Ui.ps1`

**Checkpoint**: User Stories 1 and 2 are complete — both directory bundles and Kubernetes `cert-manager` manifests can be exported and verified.

---

## Phase 5: User Story 3 - Manage Offline Root CA Key Storage, Smart Cards, and YubiKeys (Priority: P2)

**Goal**: Provide built-in workflows to offload/move the Root CA private key (and portable Root CA state) to removable offline storage (`root offload`), restore when needed (`root restore`), sign new Intermediate CAs directly from a mounted offline key path (`--offline-key`) without leaving the Root key in the active workspace, and support smart card / YubiKey hardware tokens (`root hardware-check`, `root init --hardware`, `root import-to-hardware`, and hardware-backed intermediate signing) when required host libraries/tools are available.

**Independent Test**: Offload a Root CA key to an external directory, verify `$HOMECA_DIR/root/private/ca.key.pem` is removed, sign a new Intermediate CA using `--offline-key` while confirming zero local key residue, run `root hardware-check` (verifying exit code `5` diagnostic reporting when tools are missing and exit code `0` with simulated hardware tools), and test `root init --hardware`, `root import-to-hardware`, and hardware-backed intermediate signing.

### Tests for User Story 3 ⚠️

> **NOTE: Write these tests FIRST and verify they FAIL before implementing User Story 3**

- [X] T020 [P] [US3] Add CLI contract tests for `root offload`, `root restore`, `root hardware-check`, and `root import-to-hardware` (including exit codes `2`, `4`, `5`) in `tests/contract/test_002_offline_and_export_cli.sh`
- [X] T021 [P] [US3] Write integration tests for Root CA offline offload/restore, transient `--offline-key` intermediate signing (verifying zero local key residue), hardware missing-dependency diagnostics, and simulated YubiKey/smart card key init, import, and intermediate signing in `tests/integration/test_002_us3_offline_root_and_hardware.sh`

### Implementation for User Story 3

- [X] T022 [US3] Implement Bash hardware token adapter (`hardware_check`, `hardware_init_root_key`, `hardware_import_root_key`, `hardware_sign_csr` for `yubikey` and `smartcard` providers) in `lib/bash/hardware.sh`
- [X] T023 [US3] Implement Bash `root_offload`, `root_restore`, `root_hardware_check`, `root_import_to_hardware`, and extend `root_init`, `root_sign_intermediate`, and `root_gen_crl` with `--offline-key` and `--hardware` / `--slot` support in `lib/bash/root.sh`
- [X] T024 [US3] Extend Bash `intermediate_init` with `--offline-key` and `--hardware` / `--slot` pass-through and wire new `root` subcommands (`offload`, `restore`, `hardware-check`, `import-to-hardware`) in `lib/bash/intermediate.sh` and `bin/homeca`
- [X] T025 [P] [US3] Implement PowerShell hardware token adapter (`Test-HomeCaHardware`, `Initialize-HomeCaHardwareRoot`, `Import-HomeCaKeyToHardware`, `Invoke-HomeCaHardwareSign`) in `lib/ps1/Hardware.ps1`
- [X] T026 [P] [US3] Implement PowerShell `Invoke-HomeCaRootOffload`, `Restore-HomeCaRootKey`, and extend `Root.ps1`, `Intermediate.ps1`, and `bin/homeca.ps1` with `--offline-key` and `--hardware` support in `lib/ps1/Root.ps1`, `lib/ps1/Intermediate.ps1`, and `bin/homeca.ps1`
- [X] T027 [US3] Add interactive TUI workflow for "Manage Offline Root CA & Hardware Tokens" in `lib/bash/ui.sh`
- [X] T028 [P] [US3] Add interactive TUI workflow for Offline Root CA and Hardware Token management in `lib/ps1/Ui.ps1`

**Checkpoint**: All 3 User Stories (`US1`, `US2`, `US3`) are complete and independently verified.

---

## Phase 6: Polish & Cross-Cutting Concerns

**Purpose**: Cross-shell workspace verification, PowerShell test suite updates, documentation updates, and end-to-end quickstart validation.

- [X] T029 [P] Extend PowerShell automated test suite and cross-platform workspace test to cover `intermediate export`, `--cert-manager`, and `root offload` in `tests/Run-Tests.ps1` and `tests/integration/test_cross_platform_workspace.sh`
- [X] T030 [P] Update `README.md` with documentation and examples for `intermediate export`, Kubernetes `cert-manager` manifest generation, `root offload` / `restore` / `--offline-key`, and YubiKey / smart card hardware token usage in `README.md`
- [X] T031 Execute full automated test suite (`tests/run-tests.sh`) and validate all scenarios from `specs/002-offline-root-issuer-export/quickstart.md`

---

## Dependencies & Execution Order

### Phase Dependencies

- **Phase 1: Setup (`T001`–`T002`)**: No dependencies — can start immediately.
- **Phase 2: Foundational (`T003`–`T007`)**: Depends on Phase 1 completion — **BLOCKS all user stories**.
- **Phase 3: User Story 1 (`T008`–`T013`, P1 🎯 MVP)**: Depends on Phase 2 completion. Delivers Intermediate CA issuer bundle export with full chain.
- **Phase 4: User Story 2 (`T014`–`T019`, P1)**: Depends on Phase 3 (`US1`) as it extends `intermediate export` with `--cert-manager` manifest generation.
- **Phase 5: User Story 3 (`T020`–`T028`, P2)**: Depends on Phase 2 completion (can run in parallel with `US1`/`US2` or sequentially after Phase 4).
- **Phase 6: Polish (`T029`–`T031`)**: Depends on Phases 3–5 completion.

### Within Each User Story

1. **Tests First (Mandatory TDD per Constitution Principle II)**: Contract and integration tests (`T008`–`T009`, `T014`–`T015`, `T020`–`T021`) MUST be written and verified to fail before implementing the corresponding library changes.
2. **Core Library Implementation**: Implement Bash (`lib/bash/*.sh`) and PowerShell (`lib/ps1/*.ps1`) modules.
3. **CLI & TUI Wiring**: Wire subcommands, flags, and interactive menu options in `bin/homeca`, `bin/homeca.ps1`, `lib/bash/ui.sh`, and `lib/ps1/Ui.ps1`.
4. **Verification**: Run `tests/run-tests.sh` to verify all new and existing test suites pass.

### Parallel Opportunities

- **Foundational**: Bash (`T003`, `T005`) and PowerShell (`T004`, `T006`) foundational helpers can be implemented in parallel.
- **Within User Stories**:
  - Contract and integration test tasks marked `[P]` can be authored in parallel.
  - Bash (`lib/bash/*.sh`) and PowerShell (`lib/ps1/*.ps1`) modules operate on independent files and can be implemented in parallel.

---

## Parallel Example: User Story 3

```bash
# 1. Write User Story 3 tests in parallel:
Task T020: "Add CLI contract tests for root offload/restore/hardware in tests/contract/test_002_offline_and_export_cli.sh"
Task T021: "Write integration tests for offline root & hardware tokens in tests/integration/test_002_us3_offline_root_and_hardware.sh"

# 2. Implement Bash and PowerShell hardware & offline root modules in parallel:
Task T022/T023: "Implement Bash hardware.sh and root.sh offline/hardware operations"
Task T025/T026: "Implement PowerShell Hardware.ps1 and Root.ps1 offline/hardware operations"
```

---

## Implementation Strategy

### MVP First (User Story 1 + User Story 2 Issuer & cert-manager Export)

1. Complete **Phase 1: Setup** (`T001`–`T002`)
2. Complete **Phase 2: Foundational** (`T003`–`T007`)
3. Complete **Phase 3: User Story 1** (`T008`–`T013`) — **Validate Intermediate CA issuer bundle export with full chain**
4. Complete **Phase 4: User Story 2** (`T014`–`T019`) — **Validate Kubernetes `cert-manager` YAML manifest generation**
5. Complete **Phase 5: User Story 3** (`T020`–`T028`) — **Validate Offline Root CA media offload/restore/sign and Smart Card / YubiKey integration**
6. Complete **Phase 6: Polish** (`T029`–`T031`) — **Run full regression and quickstart validation**
