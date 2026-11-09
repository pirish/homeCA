# CLI & Interactive TUI Contract: HomeCA

**Feature**: `001-ca-lifecycle-management`  
**Date**: 2026-11-08

## 1. Entrypoints & Invocation Modes

HomeCA provides two cross-platform entrypoints with identical subcommand and flag semantics:
- **Bash (Linux / macOS / WSL)**: `bin/homeca [global-options] <command> [subcommand] [flags]`
- **PowerShell (Windows / Cross-Platform)**: `bin/homeca.ps1 [global-options] <command> [subcommand] [flags]`

### Mode Switching Rules (`FR-011`, `FR-012`)
1. **Interactive TUI Mode**: Launched when invoked with no arguments (`homeca`), or with `homeca tui` / `homeca --tui`. Uses `gum` when available on `PATH` (unless `HOMECA_NO_GUM=1`), falling back to native terminal menus and prompts when `gum` is unavailable.
2. **Interactive Prompt-Assist Mode**: When a subcommand is invoked on an interactive TTY without `--non-interactive` and one or more required flags are omitted, the CLI prompts interactively only for the missing parameters.
3. **Strict Non-Interactive Mode**: Activated when `--non-interactive` is passed OR standard input is not a TTY (`! [ -t 0 ]`). Any missing required argument immediately writes an error to `stderr` and exits with code `2`.

---

## 2. Global Options & Environment Variables

| Flag | Environment Variable | Default | Description |
|------|----------------------|---------|-------------|
| `--dir <path>` | `HOMECA_DIR` | `./ca-workspace` | Path to the HomeCA workspace directory |
| `--non-interactive` | `HOMECA_NON_INTERACTIVE=1` | `false` | Never prompt; fail fast if required arguments are missing |
| `--no-gum` | `HOMECA_NO_GUM=1` | `false` | Force fallback to built-in native terminal prompts even if `gum` is installed |
| `--passphrase-file <path>` | `HOMECA_PASSPHRASE_FILE` | *(none)* | Path to file containing CA private key passphrase (or empty string for unencrypted test keys) |
| `--json` | `HOMECA_OUTPUT_JSON=1` | `false` | Emit machine-readable JSON output for `status`, `list`, and `renew` commands |
| `-h`, `--help` | — | — | Print usage information |

---

## 3. Command Reference

### 3.1 Root CA Commands (`root`)

#### `homeca root init`
Initialize the workspace and bootstrap the Root CA (`FR-001`, `FR-004`).
- `--cn <CommonName>` *(required)*: Root CA Common Name (e.g., `"HomeCA Root Authority"`).
- `--org <Organization>` *(optional, default: `"HomeCA"`)*: X.509 `O` field.
- `--country <CC>` *(optional, default: `"US"`)*: 2-letter X.509 `C` field.
- `--key-type <type>` *(optional, default: `ecdsa-p384`)*: `ecdsa-p384`, `ecdsa-p256`, `rsa-4096`.
- `--days <int>` *(optional, default: `3650`)*: Validity period in days.
- `--no-encrypt` *(optional)*: Generate Root CA private key without passphrase encryption (still protected with `0600` file permissions).
- `--force` *(optional)*: Overwrite an existing Root CA if explicitly requested.

#### `homeca root sign-intermediate`
Sign an Intermediate CA CSR on an offline/air-gapped Root CA host (`FR-004`).
- `--csr <path>` *(required)*: Path to the Intermediate CA `.csr.pem` file.
- `--out <path>` *(required)*: Output path for the signed Intermediate `.crt.pem` file.
- `--days <int>` *(optional, default: `1825`)*: Validity period in days.
- `--pathlen <int|none>` *(optional, default: `0`)*: X.509 Basic Constraints `pathlen` constraint (`0` for leaf-signing only, `>=1` or `none` for series parent intermediates).

#### `homeca root crl`
Generate or refresh the Root CA Certificate Revocation List (`root/crl/ca.crl.pem`).

---

### 3.2 Intermediate CA Commands (`intermediate`)

#### `homeca intermediate init`
Create a new Intermediate Signing CA in **parallel** (signed by Root CA) or in **series** (signed by an upstream Intermediate CA), or export a CSR for offline Root CA signing (`FR-002`, `FR-003`, `FR-004`).
- `--name <slug>` *(required)*: Unique identifier slug (e.g., `int-homelab`, `int-iot`, `int-sub-lab`).
- `--cn <CommonName>` *(required)*: Intermediate CA Common Name.
- `--parent <root|ca-slug>` *(optional, default: `root`)*: Signing parent authority (`root` for parallel topology, or an existing `<ca-slug>` for series/chained topology).
- `--pathlen <int|none>` *(optional, default: `0`)*: Basic Constraints path-length (`0` for leaf-only signing; `1` or higher to allow this intermediate to sign subordinate series intermediates).
- `--days <int>` *(optional, default: `1825`)*: Validity period in days (validated not to exceed parent CA remaining validity).
- `--key-type <type>` *(optional, default: `ecdsa-p256`)*: `ecdsa-p256`, `ecdsa-p384`, `rsa-4096`.
- `--offline-csr` *(optional)*: Generate keypair and CSR only (`status: PendingCSR`) without requiring local access to the Root CA private key.
- `--no-encrypt` *(optional)*: Generate private key without passphrase (`0600` permissions enforced).

#### `homeca intermediate import-cert`
Complete the two-step air-gapped intermediate setup by importing the Root-signed certificate (`FR-004`).
- `--name <slug>` *(required)*: Target Intermediate CA slug in `PendingCSR` state.
- `--cert <path>` *(required)*: Path to the signed Intermediate CA `.crt.pem` file.
- `--root-cert <path>` *(optional)*: Path to Root CA `.crt.pem` if not already in `$HOMECA_DIR/root/certs/ca.crt.pem`.

#### `homeca intermediate list`
List all configured Intermediate CAs with their topology (`parallel` vs `series`), parent CA, `pathlen`, validity period, and status.

---

### 3.3 Certificate Lifecycle Commands (`cert`)

#### `homeca cert create`
Issue a new end-entity leaf certificate signed by a selected Intermediate CA (`FR-005`, `FR-006`).
- `--ca <ca-slug>` *(required)*: Issuing Intermediate CA slug.
- `--name <cert-slug>` *(optional, defaults to `--cn`)*: Certificate directory/file identifier.
- `--cn <CommonName>` *(required)*: Subject Common Name (e.g., `nas.home.arpa`).
- `--san <entry[,entry...]>` *(optional, repeatable, defaults to `DNS:<cn>`)*: Subject Alternative Names (e.g., `DNS:nas.home.arpa,DNS:nas.local,IP:192.168.1.10`).
- `--profile <server|client|both>` *(optional, default: `server`)*: Extended Key Usage profile.
- `--days <int>` *(optional, default: `397`)*: Validity in days (must not exceed issuing Intermediate CA remaining validity).
- `--key-type <type>` *(optional, default: `ecdsa-p256`)*: `ecdsa-p256`, `rsa-2048`, `rsa-4096`.
- `--full-chain` *(optional)*: Automatically assemble and export `<slug>.fullchain.pem` (leaf + intermediate chain).
- `--include-root` *(optional)*: Also export `<slug>.fullchain-root.pem` (leaf + intermediates + Root CA).
- `--out-dir <path>` *(optional)*: Copy exported certificate/chain/key artifacts to the specified external directory.
- `--pkcs12` / `--pfx` *(optional)*: Also export a PKCS#12 bundle (`<slug>.p12`).
- `--pkcs12-pass <password>` *(optional, default: `""`)*: Password for the exported `.p12` archive.

#### `homeca cert export-chain`
Assemble and export the full chain (and/or PKCS#12 bundle) for an existing certificate (`FR-006`).
- `--ca <ca-slug>` *(required)*: Issuing Intermediate CA slug.
- `--name <cert-slug>` *(required)*: Existing certificate slug.
- `--include-root` *(optional)*: Include Root CA certificate in `<slug>.fullchain-root.pem`.
- `--pkcs12` / `--pfx` *(optional)*: Export `<slug>.p12`.
- `--pkcs12-pass <password>` *(optional, default: `""`)*: Password for `.p12`.
- `--out-dir <path>` *(optional)*: Destination directory for exported files.

#### `homeca cert renew`
Renew an existing certificate by reusing its recorded subject, SANs, profile, and issuing Intermediate CA (`FR-009`).
- `--ca <ca-slug>` *(optional if `--name` is unique across workspace)*: Issuing Intermediate CA slug.
- `--name <cert-slug>` *(required)*: Certificate slug to renew.
- `--days <int>` *(optional, defaults to original certificate's `days`)*: Validity period for renewed certificate.
- `--reuse-key` *(optional, default: `false`)*: Reuse the existing private key instead of generating a fresh private key.
- `--revoke-old` *(optional, default: `false`)*: Immediately revoke the superseded certificate (by default, the old certificate remains active until expiry).
- `--full-chain` *(optional)*: Export updated `<slug>.fullchain.pem`.
- `--pkcs12` *(optional)*: Export updated `<slug>.p12`.

#### `homeca cert revoke`
Revoke an issued certificate and update the issuing Intermediate CA's CRL (`FR-010`).
- `--ca <ca-slug>` *(required)*: Issuing Intermediate CA slug.
- `--name <cert-slug>` *(or `--serial <hex>`)*: Target certificate to revoke.
- `--reason <reason>` *(optional, default: `unspecified`)*: `unspecified`, `keyCompromise`, `superseded`, `cessationOfOperation`.

#### `homeca cert list` / `homeca renew status`
Inspect certificate inventory and renewal status across all (or a specific) Intermediate CAs (`FR-007`, `FR-008`).
- `--ca <ca-slug>` *(optional)*: Filter by Intermediate CA.
- `--expiring-within <days>` *(optional, default: `30`)*: Threshold window in days for flagging certificates as `ExpiringSoon`.
- `--only-expiring` *(optional)*: Show only certificates with status `ExpiringSoon` or `Expired`.

---

## 4. Exit Codes

| Exit Code | Meaning |
|-----------|---------|
| `0` | Success |
| `1` | Operational or cryptographic error (e.g., OpenSSL failure, chain validation failure) |
| `2` | Invalid arguments, missing required flags in `--non-interactive` mode, or constraint violation (e.g., `pathlen` exceeded, expired signing CA, validity exceeds parent CA) |
| `3` | Resource conflict (e.g., attempting to overwrite an existing CA or certificate without `--force`) |
| `4` | Offline Root CA private key missing when direct signing was requested without `--offline-csr` |
