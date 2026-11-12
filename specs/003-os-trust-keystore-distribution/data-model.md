# Phase 1 Data Model: OS Trust Store Import, Java Keystores & Active Directory Distribution

**Feature**: `003-os-trust-keystore-distribution`  
**Date**: 2026-11-11

## 1. OS Trust Anchor Target

Represents the operating system certificate store where HomeCA certificates are installed:

| Field | Type | Required | Default | Description |
|-------|------|----------|---------|-------------|
| `platform` | `string` | Yes | Auto-detected | `"debian"`, `"rhel"`, or `"windows"` |
| `target_root` | `string` | Yes | `"/"` (Linux) or `"LocalMachine"` (Windows) | Root filesystem path on Linux (`--target-root`) or store location scope on Windows (`LocalMachine` / `CurrentUser`) |
| `anchor_dir_or_store` | `string` | Yes | Platform-specific |<ul><li>Debian: `<target_root>/usr/local/share/ca-certificates`</li><li>RHEL: `<target_root>/etc/pki/ca-trust/source/anchors`</li><li>Windows: `Cert:\<Scope>\Root` (Root CA) and `Cert:\<Scope>\CA` (Intermediate CAs)</li></ul> |
| `prefix` | `string` | Yes | `"homeca"` | Prefix for installed Linux anchor filenames (`<prefix>-root.crt`, `<prefix>-<int-slug>.crt`) |
| `ca_selection` | `array<string>` | Yes | `["root", ...active_intermediates]` | List of CA identifiers imported (`--root-only` restricts to `["root"]`; `--ca <slug>` restricts to a specific CA) |

---

## 2. Java Keystore / Truststore Artifact

Represents a generated `.p12` (PKCS#12) or `.jks` (Java KeyStore) file consumable by JVM applications:

| Field | Type | Required | Default | Description |
|-------|------|----------|---------|-------------|
| `out_path` | `string` | Yes | N/A (`--out`) | Output file path for the generated keystore/truststore |
| `format` | `string` | Yes | `"pkcs12"` | `"pkcs12"` (`.p12` default) or `"jks"` (`.jks`, requires `keytool`) |
| `mode` | `string` | Yes | `"truststore"` | `"truststore"` (CA trust anchors) or `"identity"` (when `--leaf <cert-slug>` is provided) |
| `storepass` | `string` | Yes | `"changeit"` | Keystore password (validated to be `>= 6` characters per JVM requirement) |
| `entries` | `array<object>` | Yes | Workspace CAs | Alias-to-certificate mappings (`homeca-root`, `homeca-<int-slug>`, or `<leaf-slug>`) |
| `merged_system_cacerts` | `boolean` | Yes | `false` | `true` when `--merge-system-cacerts` cloned the base system `cacerts` prior to adding HomeCA entries |
| `permissions` | `string` | Yes | `"0644"` or `"0600"` | `"0600"` whenever `--leaf` private keys or custom `--storepass` is used; `"0644"` for default `changeit` CA-only truststores |

---

## 3. Active Directory PKI Publish Target

Represents an Active Directory Domain Controller and Enterprise PKI configuration container receiving published CA certificates:

| Field | Type | Required | Default | Description |
|-------|------|----------|---------|-------------|
| `domain_controller` | `string \| null` | No | Current AD domain | Target Domain Controller FQDN/hostname (`--dc <hostname>`) |
| `containers` | `array<string>` | Yes | `["RootCA", "SubCA"]` | `RootCA` for Root CA certificate, `SubCA` for Intermediate CA certificates, plus `NTAuthCA` when `--ntauth` is specified |
| `transport` | `string` | Yes | `"local"` or `"psremoting"` | Direct `certutil -dspublish` execution or remote PowerShell session (`Invoke-Command -ComputerName <dc>`) |

---

## 4. Extended Audit Log Actions (`$HOMECA_DIR/audit.jsonl`)

Extends the `audit.jsonl` event vocabulary from features `001` and `002`:
- `trust.install-os`: Root CA and/or Intermediate CA certificates installed into Linux (`debian` / `rhel`) or Windows (`LocalMachine` / `CurrentUser`) OS trust stores.
- `trust.java-keystore`: Java truststore or leaf identity keystore generated (`.p12` or `.jks`).
- `trust.publish-ad`: Root CA and/or Intermediate CA certificates published to Active Directory (`RootCA`, `SubCA`, `NTAuthCA`).
