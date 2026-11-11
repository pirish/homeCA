# Implementation Plan: Offline Root CA Storage & Intermediate Issuer Export

**Branch**: `002-offline-root-issuer-export` | **Date**: 2026-11-10 | **Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `/specs/002-offline-root-issuer-export/spec.md`

## Summary

This feature extends HomeCA (`bin/homeca` in Bash and `bin/homeca.ps1` in PowerShell) with two major capabilities:
1. **Intermediate CA Issuer & Kubernetes `cert-manager` Export (`US1`, `US2`)**: Adds `homeca intermediate export` to package an Intermediate Signing CA's certificate, unencrypted private key (`0600` permissions, with optional `--encrypt-key`), full upstream certificate chain (`fullchain.pem` including Root CA by default, or intermediate-only with `--exclude-root`), standalone `ca.crt.pem`, and optional Kubernetes `cert-manager` YAML manifests (`v1/Secret` + `cert-manager.io/v1` `ClusterIssuer` or `Issuer`).
2. **Offline Root CA Media & Hardware Token (Smart Card / YubiKey) Management (`US3`)**: Adds `homeca root offload` and `homeca root restore` to move the Root CA private key (and portable Root CA state backup) to removable offline media, adds `--offline-key <path>` to sign Intermediate CAs directly from mounted offline media without leaving the Root key in the active workspace, and adds `lib/bash/hardware.sh` / `lib/ps1/Hardware.ps1` for YubiKey PIV and PKCS#11 smart card readiness diagnostics (`root hardware-check`), on-token Root CA initialization (`root init --hardware`), key migration (`root import-to-hardware`), and hardware-backed intermediate signing.

## Technical Context

**Language/Version**: Bash 4.4+ / 5.x (Linux, macOS, WSL) and PowerShell 5.1+ / 7+ (Windows, Cross-Platform)

**Primary Dependencies**: OpenSSL 1.1.1+ / 3.x (required), `jq` (recommended on Bash), `base64` (standard coreutils / PowerShell `[Convert]::ToBase64String`), optional hardware token utilities (`yubico-piv-tool` / `ykman` for YubiKey PIV; `pkcs11-tool` + PKCS#11 module for Smart Cards), optional `gum` for TUI

**Storage**: Portable filesystem workspace (`$HOMECA_DIR`), external offline media directory (`--to <offline-dir>`), and optional hardware token slot (`9c` default)

**Testing**: Automated TAP-compatible Bash test suite (`tests/run-tests.sh`) and PowerShell test suite (`tests/Run-Tests.ps1`), including a mockable hardware token CLI harness for testing smart card / YubiKey workflows on any machine

**Target Platform**: Linux, macOS, Windows (via PowerShell and/or WSL), targeting external certificate issuers and Kubernetes `cert-manager` clusters

**Project Type**: CLI & Interactive TUI Scripting Toolkit (`bin/`, `lib/`, `templates/`)

**Performance Goals**: Intermediate CA issuer bundle + `cert-manager` YAML manifest generation in < 1 second non-interactively (< 30 seconds interactively per `SC-001`); Root CA offload/restore in < 1 second

**Constraints**: Strict `0600` permissions on exported private keys and `cert-manager` YAML manifests containing private keys (`FR-004`); zero residual Root private key files in `$HOMECA_DIR/root/private/` after offload or transient `--offline-key` signing (`SC-004`); graceful diagnostic reporting (exit code `5`) when optional smart card / YubiKey tools are absent (`SC-005`)

**Scale/Scope**: Extends existing HomeCA toolkit with 1 new template (`templates/cert-manager-issuer.yaml.tpl`), 2 new hardware modules (`lib/bash/hardware.sh`, `lib/ps1/Hardware.ps1`), extensions to `root`, `intermediate`, and `ui` modules, and 5 new automated test files

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle / Constraint | Pre-Research Check | Post-Design Re-Check | How Addressed in Design |
|------------------------|--------------------|----------------------|-------------------------|
| **I. Simplicity & Automation** | ✅ PASS | ✅ PASS | Single-command `intermediate export --cert-manager` and `root offload` / `--offline-key` workflows eliminate manual `base64` encoding, YAML editing, and manual key copying. Hardware tools are strictly optional. |
| **II. Test-First & Verification (NON-NEGOTIABLE)** | ✅ PASS | ✅ PASS | Contract and integration tests verify exported chain ordering via `openssl verify`, base64 decoding of `cert-manager` Secrets, `0600` permissions, zero local key residue after offload, and hardware token operations (both missing-tool diagnostics and simulated token signing). |
| **III. Auditability & Observability** | ✅ PASS | ✅ PASS | Emits structured `audit.jsonl` entries for `root.offload`, `root.restore`, `root.hardware-init`, `root.hardware-import`, and `intermediate.export`, and tracks `storage_mode` / `key_present` in `root/ca-meta.json`. |
| **IV. Offline/Air-Gapped Root CA Support** | ✅ PASS | ✅ PASS | Directly strengthens Principle IV with automated removable-media offload/restore, transient `--offline-key` signing, and smart card / YubiKey hardware token isolation. |
| **Security & Operational Constraints** | ✅ PASS | ✅ PASS | Enforces `0600` permissions on all exported private keys and `cert-manager` YAML manifests (`FR-004`); verifies public key match before deleting local Root key during `root offload`. |
| **Development Workflow & Quality Gates** | ✅ PASS | ✅ PASS | Following Spec Kit workflow (`/speckit-specify` → `/speckit-clarify` → `/speckit-plan` → `/speckit-tasks` → `/speckit-implement`). |

## Project Structure

### Documentation (this feature)

```text
specs/002-offline-root-issuer-export/
├── plan.md              # This file (/speckit-plan command output)
├── research.md          # Phase 0 output (/speckit-plan command)
├── data-model.md        # Phase 1 output (/speckit-plan command)
├── quickstart.md        # Phase 1 output (/speckit-plan command)
├── contracts/           # Phase 1 output (/speckit-plan command)
│   └── cli-contract.md  # CLI subcommands, flags, exit codes, and manifest contract
└── tasks.md             # Phase 2 output (/speckit-tasks command - NOT created by /speckit-plan)
```

### Source Code (repository root)

```text
bin/
├── homeca               # Extended with root offload/restore/hardware-check/import-to-hardware & intermediate export
└── homeca.ps1           # Extended with matching PowerShell subcommands and flags

lib/
├── bash/
│   ├── common.sh        # Extended with EXIT_HARDWARE_UNAVAILABLE=5 and base64/key verification helpers
│   ├── config.sh        # Extended with render_cert_manager_manifest helper
│   ├── hardware.sh      # NEW: Smart card (PKCS#11) & YubiKey (PIV) capability check, key init/import, and signing
│   ├── root.sh          # Extended with root_offload, root_restore, --offline-key, and --hardware support
│   ├── intermediate.sh  # Extended with intermediate_export (issuer bundle + cert-manager YAML) and --offline-key
│   ├── cert.sh          # Existing leaf certificate module
│   ├── renew.sh         # Existing renewal module
│   └── ui.sh            # Extended with TUI workflows for Intermediate Issuer/cert-manager Export & Offline Root Storage
└── ps1/
    ├── Common.ps1       # Extended with EXIT_HARDWARE_UNAVAILABLE=5 and base64 helpers
    ├── Config.ps1       # Extended with Write-HomeCaCertManagerManifest helper
    ├── Hardware.ps1     # NEW: PowerShell smart card & YubiKey capability check and token adapter
    ├── Root.ps1         # Extended with Invoke-HomeCaRootOffload, Restore-HomeCaRootKey, and --offline-key / --hardware
    ├── Intermediate.ps1 # Extended with Export-HomeCaIntermediate (issuer bundle + cert-manager YAML)
    ├── Cert.ps1         # Existing leaf certificate module
    ├── Renew.ps1        # Existing renewal module
    └── Ui.ps1           # Extended with TUI menu options for Intermediate Export and Offline Root Management

templates/
├── root-openssl.cnf.tpl         # Existing Root CA OpenSSL template
├── intermediate-openssl.cnf.tpl # Existing Intermediate CA OpenSSL template
├── leaf-ext.cnf.tpl             # Existing Leaf X.509 extension template
└── cert-manager-issuer.yaml.tpl # NEW: Parameterized Kubernetes Secret + ClusterIssuer/Issuer YAML template

tests/
├── run-tests.sh         # Existing Bash test runner
├── Run-Tests.ps1        # Extended PowerShell test suite covering intermediate export, cert-manager, and root offload
├── test-helpers.sh      # Existing Bash test helpers
├── Test-Helpers.ps1     # Existing PowerShell test helpers
├── unit/
│   ├── test_foundation.sh
│   └── test_002_manifest_and_hardware_unit.sh        # NEW: Unit tests for cert-manager YAML rendering & hardware detection
├── contract/
│   ├── test_us1_ca_foundation_cli.sh
│   ├── test_us2_cert_issuance_cli.sh
│   ├── test_us3_renewal_lifecycle_cli.sh
│   └── test_002_offline_and_export_cli.sh            # NEW: CLI contract tests for intermediate export & root offload/hardware
└── integration/
    ├── test_cross_platform_workspace.sh
    ├── test_us1_ca_foundation.sh
    ├── test_us2_cert_issuance.sh
    ├── test_us3_renewal_lifecycle.sh
    ├── test_us4_tui_and_modes.sh
    ├── test_002_us1_us2_intermediate_export.sh       # NEW: Integration tests for issuer bundle & cert-manager manifest export
    └── test_002_us3_offline_root_and_hardware.sh     # NEW: Integration tests for offline media offload/restore/sign & mock YubiKey/smartcard
```

**Structure Decision**: Builds cleanly onto the existing `bin/`, `lib/bash/`, `lib/ps1/`, `templates/`, and `tests/` architecture established in feature `001`, adding modular `hardware.sh` / `Hardware.ps1` adapters and `templates/cert-manager-issuer.yaml.tpl` while preserving 100% backward compatibility with all existing commands and tests.

## Complexity Tracking

No Constitution Check violations exist; no complexity exceptions are required.
