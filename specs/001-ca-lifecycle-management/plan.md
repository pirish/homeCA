# Implementation Plan: HomeCA Certificate Authority & Lifecycle Management

**Branch**: `001-ca-lifecycle-management` | **Date**: 2026-11-08 | **Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `/specs/001-ca-lifecycle-management/spec.md`

## Summary

HomeCA simplifies setting up and operating a private Certificate Authority foundation and managing certificate lifecycles across Unix-like (`bash`) and Windows (`powershell`) environments. The solution dynamically generates isolated OpenSSL configuration profiles for an offline-capable Root CA and any number of **parallel** or **series (chained)** Intermediate Signing CAs, issues end-entity leaf certificates with Subject Alternative Names (SANs) and single-step full-chain PEM / PKCS#12 exports, and maintains a unified JSON certificate inventory (`inventory.json`) and structured audit log (`audit.jsonl`) for automated expiration tracking, single-command certificate renewal, and CRL revocation. Both a scriptable non-interactive CLI (subcommands and flags) and an interactive Terminal UI (leveraging `gum` when installed with graceful fallback to native terminal prompts) are provided.

## Technical Context

**Language/Version**: Bash 4.4+ / 5.x (Linux, macOS, WSL) and PowerShell 5.1+ / 7+ (Windows, Cross-Platform)

**Primary Dependencies**: OpenSSL 1.1.1+ / 3.x (required cryptographic engine), `jq` (recommended on Bash for JSON processing, with built-in script fallback), `gum` (optional on Bash/PowerShell for enhanced interactive TUI styling)

**Storage**: Portable filesystem workspace (`$HOMECA_DIR`, defaulting to `./ca-workspace`) containing per-CA OpenSSL databases (`index.txt`, `serial`, `crlnumber`), JSON metadata (`ca-meta.json`, `inventory.json`), and append-only JSON Lines audit logs (`audit.jsonl`)

**Testing**: Self-contained TAP-compatible Bash test suite (`tests/run-tests.sh`) and PowerShell test suite (`tests/Run-Tests.ps1`) performing cryptographic verification via `openssl x509` and `openssl verify`

**Target Platform**: Linux, macOS, Windows (via PowerShell and/or WSL)

**Project Type**: CLI & Interactive TUI Scripting Toolkit (`bin/`, `lib/`, `templates/`)

**Performance Goals**: Complete Root + Intermediate CA foundation bootstrap in < 5 seconds non-interactively (< 2 minutes interactively per `SC-001`); single leaf certificate issuance + full-chain export in < 2 seconds non-interactively (< 1 minute interactively per `SC-002`)

**Constraints**: Strict private key permission enforcement (`0700` private directories, `0600` key files); zero private key material leaked to stdout/stderr/logs; offline/air-gapped Root CA CSR export/import support; graceful fallback when optional TUI tools (`gum`) are absent

**Scale/Scope**: Home lab and small-to-medium private PKI (dozens of parallel/series Intermediate CAs and up to thousands of tracked leaf certificates in `inventory.json`)

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle / Constraint | Pre-Research Check | Post-Design Re-Check | How Addressed in Design |
|------------------------|--------------------|----------------------|-------------------------|
| **I. Simplicity & Automation** | ✅ PASS | ✅ PASS | Deterministic CLI (`bin/homeca`, `bin/homeca.ps1`) and declarative OpenSSL templates (`templates/*.cnf.tpl`) eliminate manual config file editing (`FR-001`). Minimal runtime dependencies (`openssl` + standard shell). |
| **II. Test-First & Verification (NON-NEGOTIABLE)** | ✅ PASS | ✅ PASS | Dedicated test runners (`tests/run-tests.sh`, `tests/Run-Tests.ps1`) verify X.509 extensions, `pathlen` constraints, parallel/series chain validation (`openssl verify`), renewal lineage, and CRL checks before and during implementation. |
| **III. Auditability & Observability** | ✅ PASS | ✅ PASS | Every state-changing operation appends a structured timestamped event to `$HOMECA_DIR/audit.jsonl` (`FR-015`) and updates `$HOMECA_DIR/inventory.json` (`FR-007`). |
| **IV. Offline/Air-Gapped Root CA Support** | ✅ PASS | ✅ PASS | Root CA only signs Intermediate CAs and Root CRLs (`FR-004`). Two-step `--offline-csr` / `root sign-intermediate` / `intermediate import-cert` workflow allows the Root CA private key to reside on an air-gapped machine. |
| **Security & Operational Constraints** | ✅ PASS | ✅ PASS | Tech stack justified in `research.md`; private keys created with `umask 077` / `chmod 0600` (and restrictive ACLs on Windows); modern defaults (ECDSA P-384/P-256 or RSA 4096, SHA-256/384, 397-day leaf validity). |
| **Development Workflow & Quality Gates** | ✅ PASS | ✅ PASS | Following Spec Kit workflow (`/speckit-specify` → `/speckit-clarify` → `/speckit-plan` → `/speckit-tasks` → `/speckit-implement`). |

## Project Structure

### Documentation (this feature)

```text
specs/001-ca-lifecycle-management/
├── plan.md              # This file (/speckit-plan command output)
├── research.md          # Phase 0 output (/speckit-plan command)
├── data-model.md        # Phase 1 output (/speckit-plan command)
├── quickstart.md        # Phase 1 output (/speckit-plan command)
├── contracts/           # Phase 1 output (/speckit-plan command)
│   └── cli-contract.md  # CLI subcommands, flags, exit codes, and TUI mode rules
└── tasks.md             # Phase 2 output (/speckit-tasks command - NOT created by /speckit-plan)
```

### Source Code (repository root)

```text
bin/
├── homeca               # Main Bash entrypoint (CLI + Interactive TUI dispatcher)
└── homeca.ps1           # Main PowerShell entrypoint (CLI + Interactive TUI dispatcher)

lib/
├── bash/
│   ├── common.sh        # Logging, audit.jsonl writer, permission helpers, JSON helpers
│   ├── config.sh        # OpenSSL .cnf template rendering for Root, Intermediate, and Leaf
│   ├── root.sh          # Root CA init, offline intermediate CSR signing, Root CRL
│   ├── intermediate.sh  # Parallel & series Intermediate CA init, CSR import, chain assembly
│   ├── cert.sh          # Leaf cert creation, full-chain & PKCS#12 export, revocation
│   ├── renew.sh         # Inventory tracking, expiration calculation, single-step renewal
│   └── ui.sh            # Interactive TUI via gum with native Bash select/read fallback
└── ps1/
    ├── Common.ps1       # Logging, audit.jsonl writer, ACL helpers, JSON inventory helpers
    ├── Config.ps1       # OpenSSL .cnf template rendering
    ├── Root.ps1         # Root CA operations
    ├── Intermediate.ps1 # Parallel & series Intermediate CA operations
    ├── Cert.ps1         # Leaf certificate issuance, chain export, revocation
    ├── Renew.ps1        # Inventory inspection and renewal workflow
    └── Ui.ps1           # Interactive TUI (gum or native PowerShell console menus)

templates/
├── root-openssl.cnf.tpl         # Parameterized OpenSSL config for Root CA
├── intermediate-openssl.cnf.tpl # Parameterized OpenSSL config for Intermediate CA
└── leaf-ext.cnf.tpl             # Parameterized X.509 v3 extension template for Leaf certs

tests/
├── run-tests.sh         # Automated test runner for Bash implementation
├── Run-Tests.ps1        # Automated test runner for PowerShell implementation
├── test-helpers.sh      # Shared TAP assertions and workspace fixtures for Bash tests
├── Test-Helpers.ps1     # Shared assertions and workspace fixtures for PowerShell tests
├── unit/                # Config rendering, argument parsing, inventory state unit tests
├── contract/            # CLI flag, exit code, and non-interactive fail-fast contract tests
└── integration/         # End-to-end Root -> Parallel/Series Intermediates -> Leaf -> Renew/Revoke tests
```

**Structure Decision**: A dual-shell toolkit layout (`bin/`, `lib/bash/`, `lib/ps1/`, `templates/`, `tests/`) is selected so both Bash and PowerShell implementations share identical OpenSSL templates (`templates/*.cnf.tpl`), CLI contracts (`contracts/cli-contract.md`), and workspace data structures (`data-model.md`) while keeping shell-specific modular libraries cleanly organized.

## Complexity Tracking

No Constitution Check violations exist; no complexity exceptions are required.
