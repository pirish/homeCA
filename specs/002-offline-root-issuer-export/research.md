# Phase 0 Research: Offline Root CA Storage & Intermediate Issuer Export

**Feature**: `002-offline-root-issuer-export`  
**Date**: 2026-11-10

## 1. Intermediate CA Issuer Export Bundle & Chain Ordering

- **Decision**: Add `homeca intermediate export` (`intermediate_export` in Bash, `Export-HomeCaIntermediate` in PowerShell) to export an active Intermediate Signing CA to a target directory (`--out-dir <path>`):
  - `intermediate.crt.pem` (`0644`): The Intermediate CA's own X.509 certificate.
  - `intermediate.key.pem` (`0600`): Unencrypted PEM private key by default (converted via `openssl pkey` when the workspace key is encrypted) so automated external issuers (`cert-manager`, step-ca, Vault, Caddy) can consume it immediately, with `--encrypt-key` to preserve/apply passphrase protection (`FR-001`, `FR-004`).
  - `fullchain.pem` (`0644`): Ordered certificate chain starting with `intermediate.crt.pem`, followed by any upstream series Intermediate CAs, and ending with the Root CA certificate (`root-chain.pem`) by default (`FR-001`). Passing `--exclude-root` omits the Root CA certificate (`chain.pem`).
  - `ca.crt.pem` (`0644`): Standalone Root CA certificate.
  - Optional `intermediate.p12` (`0600`): PKCS#12 archive when `--pkcs12` / `--pfx` is requested.
- **Rationale**: External certificate issuers require both the signing keypair and the full trust chain. Defaulting `fullchain.pem` to include the Root CA while also supplying standalone `ca.crt.pem` and `--exclude-root` satisfies both `cert-manager` and reverse-proxy/ACME conventions.
- **Alternatives Considered**:
  - *Reusing `cert export-chain`*: Rejected because `cert export-chain` operates on leaf certificates under `issued/<slug>`, whereas `intermediate export` exports a CA authority bundle and generates Kubernetes `cert-manager` Issuer manifests.

## 2. Kubernetes `cert-manager` Manifest Generation

- **Decision**: Support `--cert-manager` on `homeca intermediate export` (with customization flags `--manifest-out <path>`, `--issuer-kind <ClusterIssuer|Issuer>`, `--issuer-name <name>`, `--secret-name <name>`, `--namespace <ns>`) rendered from a declarative template `templates/cert-manager-issuer.yaml.tpl`.
  - Default `issuer-kind`: `ClusterIssuer`
  - Default `namespace`: `cert-manager` (when `ClusterIssuer`) or `default` (when `Issuer`)
  - Default `secret-name`: `<ca-slug>-ca-secret`
  - Default `issuer-name`: `<ca-slug>-ca-issuer`
  - The generated manifest file is written with `0600` permissions (`FR-004`) and contains:
    1. `v1/Secret` (`type: kubernetes.io/tls`) with base64-encoded `tls.crt` (`fullchain.pem`), `tls.key` (unencrypted `intermediate.key.pem`), and `ca.crt` (`ca.crt.pem`).
    2. `cert-manager.io/v1` `ClusterIssuer` or `Issuer` with `spec.ca.secretName: <secret-name>`.
- **Rationale**: Eliminates manual base64 encoding, chain ordering mistakes, and secret-to-issuer naming mismatches when deploying private PKI intermediates to Kubernetes (`FR-002`, `FR-003`, `SC-001`, `SC-003`).
- **Alternatives Considered**:
  - *Requiring `kubectl` or `helm` to be installed*: Rejected per Constitution Principle I (minimal runtime dependencies); generating standard YAML via pure shell + `base64` works offline on any host.

## 3. Offline Root CA Removable Storage Workflow

- **Decision**: Extend `homeca root` with offline storage management subcommands and flags:
  - `homeca root offload --to <offline-dir> [--force]`: Verifies that the local Root CA key (`root/private/ca.key.pem`) exists and matches `root/certs/ca.crt.pem`, creates a self-contained Root CA directory structure at `<offline-dir>` containing `private/ca.key.pem` (`0600`), `certs/ca.crt.pem`, `ca-meta.json`, `openssl.cnf`, `index.txt`, `serial`, and `crlnumber`, verifies the copied key at the destination, removes `$HOMECA_DIR/root/private/ca.key.pem` from the active workspace, and updates `$HOMECA_DIR/root/ca-meta.json` (`storage_mode: "offline-media"`, `offline_path: "<offline-dir>"`, `key_present: false`).
  - `homeca root restore --from <offline-dir>`: Validates and copies `private/ca.key.pem` (`0600`) back into `$HOMECA_DIR/root/private/ca.key.pem` and sets `storage_mode: "local"`, `key_present: true`.
  - Transient offline signing (`--offline-key <file-or-dir>`): Supported on `homeca root sign-intermediate`, `homeca root crl`, and `homeca intermediate init`. When `--offline-key` points to a mounted offline Root CA directory or key file, OpenSSL signs directly using that external key path without copying the key back into `$HOMECA_DIR/root/private/`.
- **Rationale**: Fulfils `FR-005`, `FR-006`, and `SC-004` while ensuring the external removable drive can also serve as a complete standalone Root CA workspace on a separate air-gapped host.
- **Alternatives Considered**:
  - *Symlinking `ca.key.pem` to the USB mount*: Rejected because symlinks leave broken file references and can confuse backup scripts into following the link when mounted.

## 4. Smart Card & YubiKey Hardware Token Integration

- **Decision**: Create dedicated hardware provider modules (`lib/bash/hardware.sh` and `lib/ps1/Hardware.ps1`) supporting YubiKey PIV (`yubico-piv-tool` / `ykman`) and PKCS#11 Smart Cards (`pkcs11-tool` + OpenSSL PKCS#11 engine/provider):
  - **Capability Detection (`homeca root hardware-check [--provider <auto|yubikey|smartcard>]`)**: Checks for required CLI binaries and shared PKCS#11 libraries (`libykcs11.so`, `opensc-pkcs11.so`, `pkcs11.so`). When missing, prints an actionable diagnostic report listing the exact packages/binaries needed and exits with code `5` (`EXIT_HARDWARE_UNAVAILABLE`) without modifying workspace state (`FR-008`, `SC-005`).
  - **Hardware Operations (`FR-007`)**:
    1. **On-Token Key Generation**: `homeca root init --hardware <yubikey|smartcard> [--slot 9c]` generates the Root CA keypair directly on the token slot, generates the self-signed Root CA certificate (`root/certs/ca.crt.pem`), and sets `storage_mode: "yubikey" | "smartcard"`, `hardware_slot: "9c"`, `key_present: false` in `root/ca-meta.json`.
    2. **Import Existing Root CA Key to Token**: `homeca root import-to-hardware --provider <yubikey|smartcard> [--slot 9c] [--offline-key <path>] [--remove-local]` imports an existing Root CA private key and certificate into the hardware token slot and optionally deletes the local file key.
    3. **Hardware-Backed Intermediate Signing**: When `root/ca-meta.json` has `storage_mode` set to `"yubikey"` or `"smartcard"`, `root sign-intermediate` and `intermediate init` delegate CSR signing to the hardware token provider.
  - **Testable Provider Abstraction**: Environment variables (`HOMECA_YK_PIV_TOOL`, `HOMECA_PKCS11_TOOL`, `HOMECA_PKCS11_MODULE`) allow automated integration tests to inject a simulated hardware token CLI provider so both hardware-present and hardware-missing paths are 100% tested on any CI/dev machine.
- **Rationale**: Satisfies `FR-007`, `FR-008`, and `SC-005` while adhering to Constitution Principle II (Test-First & Verification) even on hosts without physical YubiKeys attached.
- **Alternatives Considered**:
  - *Skipping automated tests for hardware token flows*: Rejected because Constitution Principle II requires automated verification for all CA lifecycle features.
