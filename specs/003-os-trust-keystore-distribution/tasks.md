---

description: "Actionable, dependency-ordered task list for OS Trust Store Import, Java Keystores & Active Directory Distribution"
---

# Tasks: OS Trust Store Import, Java Keystores & Active Directory Distribution

**Input**: Design documents from `/specs/003-os-trust-keystore-distribution/`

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
- **Automated Tests**: `tests/run-tests.sh`, `tests/Run-Tests.ps1`, `tests/unit/`, `tests/contract/`, `tests/integration/`

---

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: Update ignore rules for generated keystores and create the `trust` module scaffolds in Bash and PowerShell.

- [X] T001 Update `.gitignore` to ignore generated Java keystore and truststore files (`*.jks`, `*truststore.p12`, `*keystore.p12`) in `.gitignore`
- [X] T002 [P] Create `lib/bash/trust.sh` and `lib/ps1/Trust.ps1` module scaffolds and source them in `bin/homeca` and `bin/homeca.ps1`

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Core exit code definition (`EXIT_TRUST_PRIVILEGE=6`), shared CA selection helpers (Root CA + all active Intermediate CAs by default, or filtered via `--root-only` / `--ca <slug>`), Linux distribution family detection (`debian` vs `rhel`), and Java password validation (`>= 6` chars).

**⚠️ CRITICAL**: No user story work can begin until this phase is complete.

- [X] T003 Extend Bash common utilities with `EXIT_TRUST_PRIVILEGE=6` and shared CA selection helper (`homeca_resolve_trust_ca_list`) in `lib/bash/common.sh`
- [X] T004 [P] Extend PowerShell common utilities with `EXIT_TRUST_PRIVILEGE=6` and shared CA selection helper (`Get-HomeCaTrustTargetCertificates`) in `lib/ps1/Common.ps1`
- [X] T005 Implement Linux distribution family auto-detection (`trust_detect_linux_distro` for `debian` and `rhel`) and Java store password validation (`trust_validate_java_storepass`) in `lib/bash/trust.sh`
- [X] T006 Write foundational unit tests for `EXIT_TRUST_PRIVILEGE=6`, `homeca_resolve_trust_ca_list`, `trust_detect_linux_distro`, and `trust_validate_java_storepass` in `tests/unit/test_003_trust_and_keystore_unit.sh`

**Checkpoint**: Foundation ready — CA selection, Linux distro detection, and Java password validation helpers are verified.

---

## Phase 3: User Story 1 - Install CA Trust Anchors into Linux OS Trust Stores (Priority: P1) 🎯 MVP

**Goal**: Enable administrators on Debian/Ubuntu-based and RHEL/Fedora/Rocky/AlmaLinux-based Linux machines to install the Root CA and all active Intermediate CAs (by default, or filtered via `--root-only` / `--ca <slug>`) into the OS trust anchor directory with `0644` permissions and trigger the system trust store rebuild (`update-ca-certificates` or `update-ca-trust extract`).

**Independent Test**: Initialize a Root CA and two Intermediate CAs, run `homeca trust install-os` against both Debian-style (`usr/local/share/ca-certificates`) and RHEL-style (`etc/pki/ca-trust/source/anchors`) target roots, verify `.crt` anchor files (`0644`), verify the OS trust update command is invoked, and verify idempotency and `trust.install-os` audit logging.

### Tests for User Story 1 ⚠️

> **NOTE: Write these tests FIRST and verify they FAIL before implementing User Story 1**

- [X] T007 [P] [US1] Write CLI contract tests for `trust install-os` argument validation (`--distro` validation, unknown `--ca`, and unprivileged write to non-writable system root returning exit code `6`) in `tests/contract/test_003_trust_and_keystore_cli.sh`
- [X] T008 [P] [US1] Write integration tests for Linux OS trust anchor installation across Debian and RHEL layouts, `--root-only` / `--ca <slug>` filtering, OS trust refresh execution, idempotency, and `trust.install-os` audit logging in `tests/integration/test_003_us1_linux_os_trust.sh`

### Implementation for User Story 1

- [X] T009 [US1] Implement Bash `trust_install_os` (supporting `--distro <auto|debian|rhel>`, `--target-root <dir>`, `--root-only`, `--ca <slug>`, `--prefix <name>`, `--no-update`, `0644` permissions, idempotency, and `trust.install-os` audit logging) in `lib/bash/trust.sh`
- [X] T010 [US1] Wire `trust install-os` subcommand in `bin/homeca`
- [X] T011 [US1] Add interactive TUI option for installing CA trust anchors into the Linux OS trust store in `lib/bash/ui.sh`

**Checkpoint**: User Story 1 is complete and independently testable — Debian and RHEL OS trust anchor installation works via CLI and TUI.

---

## Phase 4: User Story 2 - Generate Java Keystores and Truststores Consumable by Java Applications (Priority: P1)

**Goal**: Enable administrators to generate a standalone Java-consumable PKCS#12 (`.p12` default via `keytool` or OpenSSL `-jdktrust`) or JKS (`.jks` via `keytool`) truststore (containing Root CA and active Intermediate CAs, optionally merged with the system JVM `cacerts` via `--merge-system-cacerts`) and/or a Java identity keystore (`--leaf <cert-slug>` with private key and full chain, `0600` permissions).

**Independent Test**: Run `homeca trust java-keystore` in both CA truststore mode (`.p12` and `.jks`, with and without `--merge-system-cacerts`) and leaf identity keystore mode (`--leaf <slug>`), verifying keystore readability, aliases, `0600` permissions on keystores with private keys or custom passwords, idempotency, and `trust.java-keystore` audit logging.

### Tests for User Story 2 ⚠️

> **NOTE: Write these tests FIRST and verify they FAIL before implementing User Story 2**

- [X] T012 [P] [US2] Add CLI contract tests for `trust java-keystore` (`--out` required, `--storepass` shorter than 6 characters rejected with exit code `2`, `--format` validation, and overwrite conflict without `--force` returning exit code `3`) in `tests/contract/test_003_trust_and_keystore_cli.sh`
- [X] T013 [P] [US2] Write integration tests for Java `.p12` and `.jks` truststore and leaf identity keystore generation (`keytool` and OpenSSL `-jdktrust` backends, `--merge-system-cacerts`, `--leaf <slug>` with `0600` permissions, and `trust.java-keystore` audit logging) in `tests/integration/test_003_us2_java_keystore.sh`

### Implementation for User Story 2

- [X] T014 [US2] Implement Bash `trust_java_keystore` (supporting `--out`, `--format <pkcs12|jks>`, `--storepass`, `--root-only`, `--ca`, `--leaf`, `--alias`, `--merge-system-cacerts`, `--force`, and `trust.java-keystore` audit logging) in `lib/bash/trust.sh`
- [X] T015 [US2] Wire `trust java-keystore` subcommand in `bin/homeca`
- [X] T016 [P] [US2] Implement PowerShell `New-HomeCaJavaKeystore` in `lib/ps1/Trust.ps1` and wire `trust java-keystore` in `bin/homeca.ps1`
- [X] T017 [US2] Add interactive TUI workflow for generating Java truststores and identity keystores in `lib/bash/ui.sh`
- [X] T018 [P] [US2] Add interactive TUI workflow for generating Java truststores and identity keystores in `lib/ps1/Ui.ps1`

**Checkpoint**: User Stories 1 and 2 are complete — Linux OS trust anchors and Java truststores/keystores are independently verified.

---

## Phase 5: User Story 3 - Import CA Certificates into Windows Certificate Store & Distribute via Active Directory Domain Controller (Priority: P2)

**Goal**: Enable Windows administrators to import the Root CA into `Cert:\<Scope>\Root` and active Intermediate CAs into `Cert:\<Scope>\CA` (`LocalMachine` default or `CurrentUser`), and push/publish CA certificates to an Active Directory Domain Controller (`RootCA`, `SubCA`, and optional `NTAuthCA` containers via `certutil -dspublish` locally or remotely via `--dc <hostname>`).

**Independent Test**: Execute Windows Certificate Store import (`trust install-os --scope LocalMachine|CurrentUser`) and Active Directory Domain Controller publish (`trust publish-ad --dc <dc> [--ntauth]`) in automated tests, verifying Root vs Intermediate store routing (`Root` vs `CA`), AD container routing (`RootCA`, `SubCA`, `NTAuthCA`), idempotency, error handling on unreachable DCs, and `audit.jsonl` logging.

### Tests for User Story 3 ⚠️

> **NOTE: Write these tests FIRST and verify they FAIL before implementing User Story 3**

- [X] T019 [P] [US3] Add CLI contract tests for `trust publish-ad` and Windows store scope validation (`--scope <LocalMachine|CurrentUser>`, `--dc <hostname>`, `--ntauth`, unknown `--ca` rejection) in `tests/contract/test_003_trust_and_keystore_cli.sh`
- [X] T020 [P] [US3] Write integration tests for Windows Certificate Store import (`Root` vs `CA` routing, `LocalMachine` vs `CurrentUser` scope, idempotency) and Active Directory Domain Controller publishing (`RootCA`, `SubCA`, `NTAuthCA`, `--dc <hostname>`, and `trust.publish-ad` audit logging) in `tests/integration/test_003_us3_windows_and_ad_trust.sh`

### Implementation for User Story 3

- [X] T021 [US3] Implement PowerShell `Install-HomeCaWindowsTrust` and `Publish-HomeCaActiveDirectory` (supporting `Cert:\<Scope>\Root` and `Cert:\<Scope>\CA`, `certutil -dspublish`, `Invoke-Command -ComputerName <dc>`, `--ntauth`, idempotency, and audit logging) in `lib/ps1/Trust.ps1`
- [X] T022 [US3] Implement cross-platform `trust_publish_ad` and Windows store bridge in `lib/bash/trust.sh`
- [X] T023 [US3] Wire `trust install-os` and `trust publish-ad` in `bin/homeca.ps1` and `trust publish-ad` in `bin/homeca`
- [X] T024 [US3] Add interactive TUI workflow for Windows Certificate Store import and Active Directory Domain Controller publishing in `lib/ps1/Ui.ps1`
- [X] T025 [P] [US3] Add interactive TUI option for Active Directory Domain Controller publishing in `lib/bash/ui.sh`

**Checkpoint**: All 3 User Stories (`US1`, `US2`, `US3`) are complete and independently verified.

---

## Phase 6: Polish & Cross-Cutting Concerns

**Purpose**: PowerShell test suite updates, cross-platform workspace verification, documentation updates, and end-to-end quickstart validation.

- [X] T026 [P] Extend PowerShell automated test suite and cross-platform workspace test to cover `Trust.ps1`, `trust install-os`, `trust java-keystore`, and `trust publish-ad` in `tests/Run-Tests.ps1` and `tests/integration/test_cross_platform_workspace.sh`
- [X] T027 [P] Update `README.md` with documentation and examples for Linux OS trust anchors (Debian & RHEL), Java keystores/truststores, Windows Certificate Store import, and Active Directory Domain Controller distribution in `README.md`
- [X] T028 Execute full automated test suite (`tests/run-tests.sh`) and validate all scenarios from `specs/003-os-trust-keystore-distribution/quickstart.md`

---

## Dependencies & Execution Order

### Phase Dependencies

- **Phase 1: Setup (`T001`–`T002`)**: No dependencies — can start immediately.
- **Phase 2: Foundational (`T003`–`T006`)**: Depends on Phase 1 completion — **BLOCKS all user stories**.
- **Phase 3: User Story 1 (`T007`–`T011`, P1 🎯 MVP)**: Depends on Phase 2 completion. Delivers Debian & RHEL Linux OS trust anchor installation.
- **Phase 4: User Story 2 (`T012`–`T018`, P1)**: Depends on Phase 2 completion. Delivers Java PKCS#12 and JKS truststore and identity keystore creation.
- **Phase 5: User Story 3 (`T019`–`T025`, P2)**: Depends on Phase 2 completion. Delivers Windows Certificate Store import and Active Directory Domain Controller distribution.
- **Phase 6: Polish (`T026`–`T028`)**: Depends on Phases 3–5 completion.

### Within Each User Story

1. **Tests First (Mandatory TDD per Constitution Principle II)**: Contract and integration tests (`T007`–`T008`, `T012`–`T013`, `T019`–`T020`) MUST be written and verified to fail before implementing the corresponding library changes.
2. **Core Library Implementation**: Implement Bash (`lib/bash/trust.sh`) and PowerShell (`lib/ps1/Trust.ps1`) modules.
3. **CLI & TUI Wiring**: Wire subcommands, flags, and interactive menu options in `bin/homeca`, `bin/homeca.ps1`, `lib/bash/ui.sh`, and `lib/ps1/Ui.ps1`.
4. **Verification**: Run `tests/run-tests.sh` to verify all new and existing test suites pass.

---

## Parallel Example: User Story 2

```bash
# 1. Write User Story 2 tests in parallel:
Task T012: "Add CLI contract tests for trust java-keystore in tests/contract/test_003_trust_and_keystore_cli.sh"
Task T013: "Write integration tests for Java .p12 and .jks truststores/keystores in tests/integration/test_003_us2_java_keystore.sh"

# 2. Implement Bash and PowerShell Java keystore modules in parallel:
Task T014: "Implement Bash trust_java_keystore in lib/bash/trust.sh"
Task T016: "Implement PowerShell New-HomeCaJavaKeystore in lib/ps1/Trust.ps1"
```

---

## Implementation Strategy

### MVP First (User Story 1 + User Story 2 Linux OS Trust & Java Keystores)

1. Complete **Phase 1: Setup** (`T001`–`T002`)
2. Complete **Phase 2: Foundational** (`T003`–`T006`)
3. Complete **Phase 3: User Story 1** (`T007`–`T011`) — **Validate Debian & RHEL Linux OS trust anchor installation**
4. Complete **Phase 4: User Story 2** (`T012`–`T018`) — **Validate Java PKCS#12 & JKS truststore and leaf keystore generation**
5. Complete **Phase 5: User Story 3** (`T019`–`T025`) — **Validate Windows Certificate Store import & Active Directory Domain Controller push**
6. Complete **Phase 6: Polish** (`T026`–`T028`) — **Run full regression and quickstart validation**
