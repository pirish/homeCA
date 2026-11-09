# Phase 0 Research: HomeCA Certificate Authority & Lifecycle Management

**Feature**: `001-ca-lifecycle-management`  
**Date**: 2026-11-08

## 1. Dual-Shell Architecture (Bash & PowerShell) with Shared Workspace

- **Decision**: Implement modular Bash scripts (`bin/homeca` + `lib/bash/*.sh`) and PowerShell scripts (`bin/homeca.ps1` + `lib/ps1/*.ps1`) that operate on an identical on-disk workspace structure (`$HOMECA_DIR`, defaulting to `./ca-workspace`) and share parameterized OpenSSL configuration templates (`templates/*.cnf.tpl`).
- **Rationale**: The specification requires first-class support for both Bash (Linux/macOS/WSL) and PowerShell (Windows/cross-platform) with identical workspace compatibility (`FR-013`, `SC-005`). Sharing declarative OpenSSL templates and JSON/JSONL metadata ensures a workspace created in Bash can be inspected or managed from PowerShell and vice versa.
- **Alternatives Considered**:
  - *Single-shell only (Bash only)*: Rejected because the user explicitly requested PowerShell support alongside Bash.
  - *Compiled binary (Go/Rust)*: Rejected because the user explicitly asked for a collection of scripts in Bash and PowerShell wrapping OpenSSL.

## 2. OpenSSL Configuration Generation & Cryptographic Profiles

- **Decision**: Dynamically render isolated `openssl.cnf` files for the Root CA (`root/openssl.cnf`) and each Intermediate CA (`intermediates/<slug>/openssl.cnf`) during initialization, and generate ephemeral/per-certificate extension files (`certs/<slug>/ext.cnf`) during leaf or subordinate intermediate signing.
  - **Root CA Profile**: RSA 4096-bit or ECDSA P-384 (default ECDSA P-384 or RSA 4096 configurable via `--key-type`), SHA-384/SHA-256, `basicConstraints = critical, CA:true`, `keyUsage = critical, digitalSignature, cRLSign, keyCertSign`, default validity 3650 days (10 years).
  - **Intermediate CA Profile**: Default `basicConstraints = critical, CA:true, pathlen:0` for standard/parallel intermediates (`FR-003`), with `--pathlen <N|none>` to enable series (chained) parent intermediates (`pathlen:1` or higher). Default validity 1825 days (5 years).
  - **End-Entity Leaf Profiles**: Support `server` (`serverAuth`, `digitalSignature`, `keyEncipherment`), `client` (`clientAuth`, `digitalSignature`), and `both` (`serverAuth, clientAuth`), with required `subjectAltName` (`DNS:...`, `IP:...`) and default validity 397 days.
- **Rationale**: Generating dedicated `openssl.cnf` files per CA eliminates manual config editing (`FR-001`, `SC-001`) and isolates OpenSSL `ca` database files (`index.txt`, `serial`, `crlnumber`) per signing authority so parallel and series intermediates never collide.
- **Alternatives Considered**:
  - *Single global `openssl.cnf` relying on environment variables*: Rejected because concurrent or multi-intermediate operations easily corrupt shared `index.txt`/`serial` state and are harder to debug.

## 3. Parallel vs. Series Intermediate CA Hierarchy & Full-Chain Assembly

- **Decision**: Store all Intermediate CAs under `$HOMECA_DIR/intermediates/<ca-slug>/` with a `ca-meta.json` descriptor recording `parent_type` (`root` or `intermediate`), `parent_id` (`root` or `<parent-ca-slug>`), `pathlen`, and status.
  - **Parallel Intermediate**: `parent_type = "root"`, signed by Root CA (`pathlen:0` by default).
  - **Series Intermediate**: `parent_type = "intermediate"`, `parent_id = "<upstream-slug>"`, validated prior to signing to ensure the upstream Intermediate CA is active, has remaining validity covering the requested duration, and has `pathlen >= 1` (or unconstrained). Each Intermediate CA directory stores its own `chain.pem` (its certificate followed by all upstream intermediate certificates, plus `root-chain.pem` including Root CA).
  - **Full-Chain Export**: When issuing or exporting a leaf certificate with `--full-chain` (or via `export-chain`), concatenate `<leaf>.crt` + `<issuing-intermediate>/chain.pem` into `<leaf>.fullchain.pem` (and optionally `<leaf>.fullchain-root.pem` when `--include-root` is specified). When `--pkcs12` / `--pfx` is requested, run `openssl pkcs12 -export` bundling the leaf key, leaf cert, and intermediate chain into `<leaf>.p12`.
- **Rationale**: Pre-computing and verifying each Intermediate CA's upstream chain upon intermediate creation makes arbitrary series depth trivial and guarantees `O(1)` full-chain bundle assembly during leaf issuance (`FR-002`, `FR-003`, `FR-006`).
- **Alternatives Considered**:
  - *Nested filesystem directories for series intermediates (`intermediates/int-a/intermediates/int-b`)*: Rejected because deep filesystem nesting complicates CLI addressing, path lengths on Windows, and inventory scanning across all intermediates.

## 4. Two-Step Air-Gapped Root CA Workflow

- **Decision**: Support both direct signing (when `$HOMECA_DIR/root/private/ca.key.pem` is present locally) and a two-step air-gapped flow (`FR-004`):
  1. `intermediate init --name <slug> --offline-csr`: Generates the Intermediate CA keypair, workspace, and `<slug>.csr.pem` without requiring the Root CA private key, marking the Intermediate CA status as `PendingCSR`.
  2. `root sign-intermediate --csr <path> --out <signed.crt.pem> [--pathlen N]`: Executed on the offline Root CA host to sign the CSR using the Root CA configuration.
  3. `intermediate import-cert --name <slug> --cert <signed.crt.pem> [--root-cert <root.crt.pem>]`: Imports the signed certificate, validates the cryptographic chain, assembles `chain.pem`, and transitions the Intermediate CA status to `Active`.
- **Rationale**: Directly satisfies Constitution Principle IV (Offline/Air-Gapped Root CA Support) and the clarified `FR-004` requirement without complicating single-host home lab setups where the Root key is temporarily unlocked locally.
- **Alternatives Considered**:
  - *Manual OpenSSL commands for air-gapped Root signing*: Rejected because it violates Principle I (Simplicity & Automation).

## 5. Renewal Tracking Inventory & Structured Audit Logging

- **Decision**: Maintain two human-inspectable, cross-platform data files at the workspace root (`$HOMECA_DIR/`):
  - `inventory.json`: Array of certificate records across all Intermediate CAs (serial, slug, subject, SANs, profile, issuing CA slug, `not_before`, `not_after`, status, `replaces_serial`, `replaced_by_serial`, file paths). Updated atomically whenever a certificate is issued, renewed, or revoked, and dynamically evaluated against current UTC time and the warning threshold (default 30 days) during `renew list` / `status`.
  - `audit.jsonl`: Append-only JSON Lines log recording every state-changing action (`timestamp`, `action`, `actor`, `ca_id`, `serial`, `subject`, `status`, `message`).
- **Rationale**: JSON and JSONL are natively supported in PowerShell (`ConvertFrom-Json`/`ConvertTo-Json`) and easily handled in Bash via `jq` (installed on host) with a pure-Bash/awk fallback helper for minimal environments. Satisfies `FR-007` through `FR-010`, `FR-015`, and Constitution Principle III.
- **Alternatives Considered**:
  - *Relying solely on OpenSSL `index.txt`*: Rejected because OpenSSL's flat-tab `index.txt` does not store Subject Alternative Names (SANs), certificate profile types, or renewal lineage (`replaces_serial`), which are required for zero-reentry single-command renewal (`FR-009`, `SC-004`).

## 6. Interactive TUI (`gum` + Graceful Fallback) & CLI Mode Switching

- **Decision**: Implement a UI adapter module (`lib/bash/ui.sh` and `lib/ps1/Ui.ps1`):
  - **Trigger Rules (`FR-011`, `FR-012`)**:
    - Invoking `homeca` with no arguments or `homeca tui` / `--tui` launches the main interactive menu loop.
    - Invoking a subcommand with missing required flags in an interactive TTY (`[ -t 0 ]` / `[Environment]::UserInteractive`) prompts only for the missing inputs unless `--non-interactive` is passed.
    - When `--non-interactive` is passed or stdin is not a TTY, any missing required flag causes immediate exit with code `2` and an actionable error message to `stderr`.
  - **TUI Backend**: On Bash, if `gum` is available in `PATH` (and `HOMECA_NO_GUM` is not set), use `gum choose`, `gum input`, `gum confirm`, `gum style`, and `gum table` for an attractive interactive TUI. If `gum` is absent (or in PowerShell where `gum.exe` is not installed), fall back seamlessly to clean ANSI-formatted native numbered selection menus and read prompts.
- **Rationale**: Fulfils the user's explicit request for a command/flag CLI minimum plus an attractive TUI via `gum` with full cross-platform fallback (`FR-011`, `FR-012`).
- **Alternatives Considered**:
  - *Hard dependency on `gum`*: Rejected because `gum` may not be installed on minimal servers or Windows hosts (`Edge Cases: Missing Optional UI Dependencies`).

## 7. Automated Testing & Chain Verification Strategy

- **Decision**: Build a zero-dependency automated test runner (`tests/run-tests.sh` for Bash and `tests/Run-Tests.ps1` for PowerShell) executing unit, contract, and end-to-end integration tests in isolated temporary workspaces (`mktemp -d`). Every issued certificate and exported chain in tests is verified using `openssl x509 -noout -text`, `openssl verify -CAfile ... -untrusted ...`, and `openssl verify -crl_check`.
- **Rationale**: Directly enforces Constitution Principle II (Test-First & Verification) without requiring external test frameworks (`bats` is not installed in the environment).
- **Alternatives Considered**:
  - *Requiring `bats-core` installation*: Rejected because `bats` is not pre-installed in the workspace environment; a self-contained TAP-compatible Bash test harness runs everywhere out of the box.
