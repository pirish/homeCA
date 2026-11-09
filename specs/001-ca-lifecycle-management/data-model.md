# Phase 1 Data Model: HomeCA Certificate Authority & Lifecycle Management

**Feature**: `001-ca-lifecycle-management`  
**Date**: 2026-11-08

## 1. On-Disk Workspace Structure (`$HOMECA_DIR`)

Both Bash (`bin/homeca`) and PowerShell (`bin/homeca.ps1`) operate on an identical, portable directory hierarchy rooted at `$HOMECA_DIR` (defaults to `./ca-workspace`):

```text
$HOMECA_DIR/
├── inventory.json                   # Unified certificate & renewal tracking registry
├── audit.jsonl                      # Append-only structured audit log (JSON Lines)
├── root/                            # Root CA directory
│   ├── ca-meta.json                 # Root CA metadata descriptor
│   ├── openssl.cnf                  # Generated Root CA OpenSSL configuration
│   ├── index.txt                    # OpenSSL database index
│   ├── serial                       # Next hex serial number (e.g., 1000)
│   ├── crlnumber                    # Next CRL number (e.g., 1000)
│   ├── private/                     # Mode 0700 directory
│   │   └── ca.key.pem               # Mode 0600 Root CA private key (may be moved offline)
│   ├── certs/
│   │   └── ca.crt.pem               # Root CA self-signed certificate
│   ├── newcerts/                    # Archive of signed intermediate certs by serial
│   └── crl/
│       └── ca.crl.pem               # Root CA Certificate Revocation List
└── intermediates/                   # All parallel and series Intermediate Signing CAs
    └── <ca-slug>/                   # e.g., "int-homelab", "int-iot", "int-series-sub1"
        ├── ca-meta.json             # Intermediate CA metadata & parent lineage
        ├── openssl.cnf              # Generated Intermediate CA OpenSSL configuration
        ├── index.txt                # OpenSSL database index for this intermediate
        ├── serial                   # Next hex serial number
        ├── crlnumber                # Next CRL number
        ├── private/                 # Mode 0700 directory
        │   └── intermediate.key.pem # Mode 0600 Intermediate CA private key
        ├── csr/
        │   └── intermediate.csr.pem # CSR (used for direct signing or offline air-gapped signing)
        ├── certs/
        │   ├── intermediate.crt.pem # Signed Intermediate CA certificate
        │   ├── chain.pem            # Ordered chain of intermediates (this cert -> upstream intermediates)
        │   └── root-chain.pem       # Ordered full chain including Root CA (this cert -> ... -> Root CA)
        ├── newcerts/                # OpenSSL archive by serial
        ├── crl/
        │   └── intermediate.crl.pem # Intermediate CA CRL
        └── issued/                  # End-entity leaf certificates issued by this Intermediate CA
            └── <cert-slug>/         # e.g., "nas.home.arpa" or "nas.home.arpa-20261108"
                ├── cert-meta.json   # Per-certificate metadata snapshot
                ├── ext.cnf          # Generated X.509 v3 extension config (SANs, keyUsage, EKU)
                ├── private/
                │   └── <slug>.key.pem          # Mode 0600 leaf private key
                ├── csr/
                │   └── <slug>.csr.pem          # Leaf CSR
                └── certs/
                    ├── <slug>.crt.pem          # Signed leaf certificate (PEM)
                    ├── <slug>.fullchain.pem    # Leaf cert + Intermediate chain (PEM)
                    ├── <slug>.fullchain-root.pem # Optional: Leaf + Intermediates + Root (PEM)
                    └── <slug>.p12              # Optional: PKCS#12 bundle (.p12/.pfx)
```

---

## 2. Core Entities & Schemas

### 2.1 Root CA & Intermediate CA Metadata (`ca-meta.json`)

Stored at `$HOMECA_DIR/root/ca-meta.json` and `$HOMECA_DIR/intermediates/<ca-slug>/ca-meta.json`.

| Field | Type | Required | Description |
|-------|------|----------|-------------|
| `id` | `string` | Yes | `"root"` for Root CA, or unique `<ca-slug>` for Intermediate CA |
| `type` | `string` | Yes | `"root"` or `"intermediate"` |
| `parent_type` | `string` | Yes | `"self"` (Root), `"root"` (parallel intermediate), or `"intermediate"` (series intermediate) |
| `parent_id` | `string` | Yes | `"root"` or upstream `<parent-ca-slug>` |
| `subject` | `string` | Yes | Full X.509 Distinguished Name (e.g., `/C=US/O=HomeCA/CN=HomeCA Root`) |
| `common_name` | `string` | Yes | CN attribute |
| `key_type` | `string` | Yes | `"ecdsa-p384"`, `"ecdsa-p256"`, `"rsa-4096"`, or `"rsa-2048"` |
| `pathlen` | `integer \| null` | Yes | `null` (unconstrained on Root) or `0` (default on Intermediate) or `>= 1` (series parent intermediate) |
| `serial` | `string \| null` | Yes | Hex serial number once signed (`null` while in `PendingCSR` state) |
| `not_before` | `string \| null` | Yes | ISO-8601 UTC timestamp (`YYYY-MM-DDTHH:MM:SSZ`) |
| `not_after` | `string \| null` | Yes | ISO-8601 UTC timestamp (`YYYY-MM-DDTHH:MM:SSZ`) |
| `status` | `string` | Yes | `"Active"`, `"PendingCSR"`, `"Expired"`, or `"Revoked"` |
| `created_at` | `string` | Yes | ISO-8601 UTC creation timestamp |

**Validation & State Rules**:
- **Parallel vs. Series**:
  - When `parent_type == "root"`, the Intermediate CA is created in **parallel** directly under the Root CA.
  - When `parent_type == "intermediate"`, the parent Intermediate CA MUST have `status == "Active"` and either `pathlen == null` or `pathlen >= 1`. If a child intermediate requires `child.pathlen = K`, the parent MUST have `parent.pathlen > K` (or `null`).
- **Offline Air-Gapped Transitions**:
  - `PendingCSR` → `Active` (when `intermediate import-cert` validates and installs the Root-signed certificate).

---

### 2.2 Certificate Inventory & Renewal Tracking Record (`inventory.json`)

Stored at `$HOMECA_DIR/inventory.json` as a JSON object with `version: "1.0"` and an `items` array containing every issued end-entity certificate across all Intermediate CAs.

| Field | Type | Required | Description |
|-------|------|----------|-------------|
| `cert_id` | `string` | Yes | Unique composite key `<ca-slug>:<serial>` |
| `slug` | `string` | Yes | Certificate identifier/directory slug (e.g., `vault.home.arpa`) |
| `serial` | `string` | Yes | Hex certificate serial number issued by `<ca_id>` |
| `ca_id` | `string` | Yes | Issuing Intermediate CA `<ca-slug>` |
| `profile` | `string` | Yes | `"server"`, `"client"`, or `"both"` |
| `subject` | `string` | Yes | Full X.509 Distinguished Name |
| `common_name` | `string` | Yes | Certificate Common Name (CN) |
| `sans` | `string[]` | Yes | Array of SAN entries (e.g., `["DNS:vault.home.arpa", "IP:192.168.1.50"]`) |
| `key_type` | `string` | Yes | `"ecdsa-p256"`, `"rsa-2048"`, `"rsa-4096"`, etc. |
| `days` | `integer` | Yes | Configured validity duration in days (default `397`) |
| `not_before` | `string` | Yes | ISO-8601 UTC start timestamp |
| `not_after` | `string` | Yes | ISO-8601 UTC expiration timestamp |
| `status` | `string` | Yes | Stored base state: `"Active"` or `"Revoked"` (computed runtime states: `"ExpiringSoon"`, `"Expired"`) |
| `revoked_at` | `string \| null` | No | ISO-8601 UTC timestamp if revoked |
| `revocation_reason` | `string \| null` | No | Optional CRL reason (`unspecified`, `keyCompromise`, `superseded`, `cessationOfOperation`) |
| `replaces_serial` | `string \| null` | No | Hex serial of the predecessor certificate if created via renewal |
| `replaced_by_serial` | `string \| null` | No | Hex serial of the successor certificate once renewed |
| `cert_path` | `string` | Yes | Workspace-relative path to `<slug>.crt.pem` |
| `key_path` | `string` | Yes | Workspace-relative path to `<slug>.key.pem` |
| `fullchain_path` | `string \| null` | No | Workspace-relative path to `<slug>.fullchain.pem` if exported |
| `pkcs12_path` | `string \| null` | No | Workspace-relative path to `<slug>.p12` if exported |

**Lifecycle State Transitions**:
1. **Issuance**: Created in `"Active"` state (`replaces_serial: null`, `replaced_by_serial: null`).
2. **Dynamic Expiration Evaluation**:
   - If `status == "Revoked"`, effective status is `Revoked`.
   - Else if `now >= not_after`, effective status is `Expired`.
   - Else if `(not_after - now) <= warning_days` (default `30` days), effective status is `ExpiringSoon`.
   - Else effective status is `Active`.
3. **Renewal (`FR-009`)**:
   - Reads the existing record's `subject`, `common_name`, `sans`, `profile`, `key_type`, `days`, and `ca_id`.
   - Generates a new private key by default (or reuses `key_path` if `--reuse-key` is passed).
   - Signs the new certificate with a new `serial`, sets `new_record.replaces_serial = old_record.serial`, and updates `old_record.replaced_by_serial = new_record.serial`.
   - Keeps `old_record.status = "Active"` until natural expiry unless `--revoke-old` is explicitly passed.
4. **Revocation (`FR-010`)**:
   - Transitions `status` to `"Revoked"`, sets `revoked_at`, revokes in the Intermediate CA's OpenSSL `index.txt`, and regenerates `intermediate.crl.pem`.

---

### 2.3 Structured Audit Log Entry (`audit.jsonl`)

Stored at `$HOMECA_DIR/audit.jsonl` as one JSON object per line (`FR-015`, Constitution Principle III).

```json
{
  "timestamp": "2026-11-08T23:15:00Z",
  "action": "cert.issue",
  "ca_id": "int-homelab",
  "serial": "1001",
  "subject": "/C=US/O=HomeCA/CN=nas.home.arpa",
  "outcome": "success",
  "details": "Issued server certificate with 2 SANs; exported fullchain.pem"
}
```

**Supported `action` values**:
- `root.init`, `root.sign-intermediate`, `root.crl`
- `intermediate.init`, `intermediate.import-cert`, `intermediate.revoke`, `intermediate.crl`
- `cert.issue`, `cert.export-chain`, `cert.renew`, `cert.revoke`
