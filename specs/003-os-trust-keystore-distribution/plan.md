# Implementation Plan: OS Trust Store Import, Java Keystores & Active Directory Distribution

**Branch**: `003-os-trust-keystore-distribution` | **Date**: 2026-11-11 | **Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `/specs/003-os-trust-keystore-distribution/spec.md`

## Summary

Extend HomeCA (`bin/homeca`, `bin/homeca.ps1`, `lib/bash/`, `lib/ps1/`) with a new `trust` command group and interactive TUI workflows that solve client certificate trust across heterogeneous environments:
1. **Linux OS Trust Anchors (`homeca trust install-os`)**: Auto-detects and supports both **Debian/Ubuntu** (`/usr/local/share/ca-certificates/*.crt` + `update-ca-certificates`) and **RHEL/Fedora/Rocky/AlmaLinux** (`/etc/pki/ca-trust/source/anchors/*.crt` + `update-ca-trust extract`), installing the Root CA and all active Intermediate CAs by default (with `--root-only`, `--ca <slug>`, `--distro`, and `--target-root` overrides).
2. **Java Keystore & Truststore Generation (`homeca trust java-keystore`)**: Generates Java-consumable truststores (Root CA + active Intermediate CAs) and leaf identity keystores (`--leaf <slug>`) in PKCS#12 (`.p12` default via `keytool` or OpenSSL 3.2 `-jdktrust`) or JKS (`.jks` via `keytool`), supporting `--merge-system-cacerts` and enforcing Java's `>= 6`-character password requirement.
3. **Windows Certificate Store & Active Directory Distribution (`homeca.ps1 trust install-os` & `publish-ad`)**: Imports Root CA into `Cert:\<Scope>\Root` and Intermediate CAs into `Cert:\<Scope>\CA`, and pushes/publishes CA certificates to an Active Directory Domain Controller (`RootCA`, `SubCA`, and optional `NTAuthCA` via `certutil -dspublish` locally or remotely via `--dc <hostname>`).

## Technical Context

**Language/Version**: Bash 5.x (Linux/macOS) and PowerShell 7+ / Windows PowerShell 5.1+  
**Primary Dependencies**: `openssl` (3.x, including `openssl pkcs12 -jdktrust`), `jq`, OS trust utilities (`update-ca-certificates` on Debian/Ubuntu, `update-ca-trust` on RHEL/Fedora), optional Java `keytool`, Windows `Import-Certificate` / `certutil.exe`, optional `gum` for TUI  
**Storage**: Local CA workspace (`$HOMECA_DIR`), OS trust anchor directories (`/usr/local/share/ca-certificates`, `/etc/pki/ca-trust/source/anchors`, `Cert:\LocalMachine\Root`, `Cert:\LocalMachine\CA`), generated `.p12`/`.jks` files, and `$HOMECA_DIR/audit.jsonl`  
**Testing**: TAP-compliant Bash test runner (`tests/run-tests.sh`) and PowerShell test runner (`tests/Run-Tests.ps1`) with mockable OS trust, `keytool`, Windows Certificate Store, and Active Directory DC publish adapters  
**Target Platform**: Linux (Debian/Ubuntu and RHEL/Fedora/Rocky/AlmaLinux families), Windows / Active Directory Domain Environments  
**Project Type**: CLI & Interactive TUI Certificate Authority Automation Toolkit  
**Performance Goals**: OS trust installation and Java keystore creation complete in `< 5` seconds locally  
**Constraints**: Idempotent repeat executions; `0644` permissions on OS trust anchors; `0600` permissions on Java keystores containing private keys or custom passwords; `>= 6` char Java password validation  
**Scale/Scope**: Single Root CA + multiple parallel/series Intermediate CAs + fleet-wide Linux, JVM, Windows, and Active Directory trust distribution

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle / Constraint | Pre-Research Check | Post-Design Check | Notes |
|------------------------|--------------------|-------------------|-------|
| **I. Simplicity & Automation** | ✅ PASS | ✅ PASS | Single-command CLI (`homeca trust install-os`, `java-keystore`, `publish-ad`) + TUI options; works without Java installed via OpenSSL `-jdktrust`. |
| **II. Test-First & Verification (NON-NEGOTIABLE)** | ✅ PASS | ✅ PASS | Contract, unit, and integration tests cover Debian/RHEL trust anchor installation, `.p12`/`.jks` Java keystore verification, Windows store routing, and AD DC publishing before implementation. |
| **III. Auditability & Observability** | ✅ PASS | ✅ PASS | Logs `trust.install-os`, `trust.java-keystore`, and `trust.publish-ad` to `$HOMECA_DIR/audit.jsonl`. |
| **IV. Offline/Air-Gapped Root CA Support** | ✅ PASS | ✅ PASS | Trust installation and AD publishing require only public `.crt.pem` files (`root/certs/ca.crt.pem` and `intermediate.crt.pem`), never touching the offline Root CA private key. |
| **Security: Private Key Protection** | ✅ PASS | ✅ PASS | Leaf identity keystores enforce `0600` permissions; `.gitignore` updated to ignore `*.jks` and `*.truststore.*`. |

## Project Structure

### Documentation (this feature)

```text
specs/003-os-trust-keystore-distribution/
├── plan.md              # This file (/speckit-plan command output)
├── research.md          # Phase 0 output (/speckit-plan command)
├── data-model.md        # Phase 1 output (/speckit-plan command)
├── quickstart.md        # Phase 1 output (/speckit-plan command)
├── contracts/
│   └── cli-contract.md  # Phase 1 CLI & TUI contract
└── tasks.md             # Phase 2 output (/speckit-tasks command)
```

### Source Code (repository root)

```text
bin/
├── homeca               # Extended with 'trust' command group (install-os, java-keystore, publish-ad)
└── homeca.ps1           # Extended with 'trust' command group (install-os, java-keystore, publish-ad)

lib/
├── bash/
│   ├── common.sh        # Extended with EXIT_TRUST_PRIVILEGE=6
│   ├── trust.sh         # NEW: Linux OS trust installer (Debian/RHEL), Java keystore generator, AD publish bridge
│   └── ui.sh            # Extended with OS Trust, Java Keystore & AD Distribution TUI workflows
└── ps1/
    ├── Common.ps1       # Extended with EXIT_TRUST_PRIVILEGE=6
    ├── Trust.ps1        # NEW: Windows Certificate Store importer, AD DC publisher, Java keystore generator
    └── Ui.ps1           # Extended with Windows Store, AD DC & Java Keystore TUI workflows

tests/
├── unit/
│   └── test_003_trust_and_keystore_unit.sh
├── contract/
│   └── test_003_trust_and_keystore_cli.sh
└── integration/
    ├── test_003_us1_linux_os_trust.sh
    ├── test_003_us2_java_keystore.sh
    └── test_003_us3_windows_and_ad_trust.sh
```

**Structure Decision**: Adds dedicated modular `lib/bash/trust.sh` and `lib/ps1/Trust.ps1` libraries wired into `bin/homeca`, `bin/homeca.ps1`, `lib/bash/ui.sh`, and `lib/ps1/Ui.ps1`, keeping trust distribution cleanly separated from CA signing logic.

## Complexity Tracking

> No Constitution violations exist. Table omitted per template instructions.
