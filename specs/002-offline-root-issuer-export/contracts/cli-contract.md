# CLI & Interactive TUI Contract: Offline Root CA Storage & Intermediate Issuer Export

**Feature**: `002-offline-root-issuer-export`  
**Date**: 2026-11-10

## 1. Root CA Offline & Hardware Token Commands (`root`)

### 1.1 `homeca root offload`
Move the Root CA private key to an external offline storage directory and copy Root CA public state (`ca.crt.pem`, `ca-meta.json`, `index.txt`, `serial`, `crlnumber`) so the external directory is a self-contained portable Root CA bundle (`FR-005`).
- `--to <path>` *(required)*: Target external storage directory path.
- `--force` *(optional)*: Overwrite existing files in `--to` if already present.

### 1.2 `homeca root restore`
Restore the Root CA private key from an external offline storage directory back into the active workspace (`$HOMECA_DIR/root/private/ca.key.pem`) (`FR-005`).
- `--from <path>` *(optional if `offline_path` is recorded in `root/ca-meta.json`)*: Source offline storage directory or key file path.

### 1.3 `homeca root hardware-check`
Detect whether smart card (PKCS#11 / OpenSC) and/or YubiKey (`yubico-piv-tool` / `ykman`) libraries and CLI tools are installed on the host and whether a token is reachable (`FR-008`).
- `--provider <auto|yubikey|smartcard>` *(optional, default: `auto`)*: Target hardware provider to check.
- `--json` *(global flag)*: Output structured JSON readiness report.

### 1.4 `homeca root init` (Extended Flags)
Extends `homeca root init` from feature `001` to support on-token key generation (`FR-007`):
- `--hardware <yubikey|smartcard>` *(optional)*: Generate the Root CA private key directly on the hardware token instead of the local filesystem.
- `--slot <slot-id>` *(optional, default: `9c`)*: Hardware token slot or PKCS#11 key ID.

### 1.5 `homeca root import-to-hardware`
Import an existing local or offline Root CA private key and certificate onto a smart card or YubiKey (`FR-007`).
- `--provider <yubikey|smartcard>` *(required)*: Target hardware token type.
- `--slot <slot-id>` *(optional, default: `9c`)*: Target PIV slot or PKCS#11 ID.
- `--offline-key <path>` *(optional)*: Path to external offline Root CA key or directory if the key was already offloaded.
- `--remove-local` *(optional)*: Remove `$HOMECA_DIR/root/private/ca.key.pem` from the local workspace after verifying hardware import.

### 1.6 `homeca root sign-intermediate` & `homeca intermediate init` (Extended Offline/Hardware Signing Flags)
Extends Intermediate CA signing commands to use an external offline key or hardware token without restoring the key to the local workspace (`FR-006`, `FR-007`):
- `--offline-key <path>` *(optional)*: Path to the mounted offline Root CA directory or `ca.key.pem` file. Used transiently during signing; leaves zero private key files in `$HOMECA_DIR/root/private/`.
- `--hardware <yubikey|smartcard>` *(optional, auto-detected from `root/ca-meta.json` when `storage_mode` is `yubikey` or `smartcard`)*: Sign the Intermediate CA CSR using the hardware token.
- `--slot <slot-id>` *(optional, defaults to value in `root/ca-meta.json` or `9c`)*: Hardware slot identifier.

---

## 2. Intermediate CA Issuer & `cert-manager` Export Commands (`intermediate`)

### 2.1 `homeca intermediate export`
Export an Intermediate Signing CA's certificate, private key, full chain, Root CA certificate, and optional Kubernetes `cert-manager` manifest (`FR-001`–`FR-004`).
- `--name <ca-slug>` *(required)*: Active Intermediate CA slug to export.
- `--out-dir <path>` *(optional if `--manifest-out` is specified; required otherwise)*: Destination directory for the exported issuer bundle (`intermediate.crt.pem`, `intermediate.key.pem`, `fullchain.pem`, `ca.crt.pem`).
- `--exclude-root` *(optional, default: `false`)*: Omit the Root CA certificate from `fullchain.pem` and `cert-manager` `tls.crt` (by default, the Root CA is included at the end of `fullchain.pem` / `tls.crt`).
- `--encrypt-key` *(optional, default: `false`)*: Preserve or apply passphrase encryption on the exported `intermediate.key.pem` (by default, exported `intermediate.key.pem` is unencrypted with `0600` permissions for external issuer compatibility).
- `--pkcs12` / `--pfx` *(optional)*: Also export `intermediate.p12` containing the intermediate key, certificate, and full chain.
- `--pkcs12-pass <password>` *(optional, default: `""`)*: Password for `intermediate.p12`.
- `--cert-manager` *(optional)*: Generate a Kubernetes `cert-manager` YAML manifest (`Secret` + `ClusterIssuer`/`Issuer`).
- `--manifest-out <file>` *(optional, defaults to `<out-dir>/cert-manager-issuer.yaml`)*: Output file path for the Kubernetes YAML manifest.
- `--issuer-kind <ClusterIssuer|Issuer>` *(optional, default: `ClusterIssuer`)*: Kubernetes resource kind for the `cert-manager` issuer.
- `--issuer-name <name>` *(optional, default: `<ca-slug>-ca-issuer`)*: Metadata name for the `Issuer` / `ClusterIssuer`.
- `--secret-name <name>` *(optional, default: `<ca-slug>-ca-secret`)*: Metadata name for the Kubernetes TLS `Secret`.
- `--namespace <namespace>` *(optional, default: `cert-manager` for `ClusterIssuer`, `default` for `Issuer`)*: Kubernetes namespace for the `Secret` (and `Issuer` when namespace-scoped).
- `--force` *(optional)*: Overwrite existing exported files in `--out-dir` or `--manifest-out`.

---

## 3. Interactive TUI Extensions (`homeca tui`)

The interactive TUI menu (`lib/bash/ui.sh` and `lib/ps1/Ui.ps1`) is expanded with:
- **Export Intermediate CA for External Issuer / cert-manager**: Prompts for Intermediate CA selection, output directory, whether to generate a Kubernetes `cert-manager` manifest (and its `ClusterIssuer`/`Issuer`, namespace, and secret name options).
- **Manage Offline Root CA & Hardware Tokens**: Prompts to check hardware token readiness (`hardware-check`), offload Root CA key to external storage (`offload`), restore Root CA key (`restore`), or import Root CA key to YubiKey/smart card (`import-to-hardware`).

---

## 4. Exit Codes

| Exit Code | Meaning |
|-----------|---------|
| `0` | Success |
| `1` | Operational or cryptographic error (OpenSSL failure, key/cert mismatch) |
| `2` | Invalid arguments or missing required flags in `--non-interactive` mode |
| `3` | Resource conflict (target export directory/manifest exists without `--force`) |
| `4` | Offline Root CA private key missing (and no `--offline-key`, `--offline-csr`, or hardware token available) |
| `5` | Hardware token libraries/tools unavailable on host or hardware token not detected |
