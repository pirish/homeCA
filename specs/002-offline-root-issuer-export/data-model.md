# Phase 1 Data Model: Offline Root CA Storage & Intermediate Issuer Export

**Feature**: `002-offline-root-issuer-export`  
**Date**: 2026-11-10

## 1. Extended Root CA Metadata (`$HOMECA_DIR/root/ca-meta.json`)

The `root/ca-meta.json` schema introduced in feature `001` is extended with backward-compatible fields for tracking offline storage and hardware token state:

| Field | Type | Required | Default | Description |
|-------|------|----------|---------|-------------|
| `id` | `string` | Yes | `"root"` | Always `"root"` |
| `type` | `string` | Yes | `"root"` | Always `"root"` |
| `storage_mode` | `string` | Yes | `"local"` | `"local"`, `"offline-media"`, `"yubikey"`, or `"smartcard"` |
| `key_present` | `boolean` | Yes | `true` | `true` if `root/private/ca.key.pem` resides in the local workspace; `false` when offloaded or stored on hardware token |
| `offline_path` | `string \| null` | No | `null` | Last known external directory path where the Root CA bundle was offloaded (`storage_mode == "offline-media"`) |
| `hardware_provider` | `string \| null` | No | `null` | `"yubikey"` or `"smartcard"` when backed by a hardware token |
| `hardware_slot` | `string \| null` | No | `null` | PIV slot (default `"9c"`) or PKCS#11 key ID/URI when backed by a hardware token |

**State Transitions for Root CA Key Storage**:
1. **Local Initialization (`root init`)**: `storage_mode = "local"`, `key_present = true`, `offline_path = null`, `hardware_provider = null`.
2. **Hardware Token Initialization (`root init --hardware <yubikey|smartcard>`)**: `storage_mode = "<provider>"`, `key_present = false`, `hardware_provider = "<provider>"`, `hardware_slot = "<slot>"`.
3. **Offload to Removable Media (`root offload --to <dir>`)**: `storage_mode = "offline-media"`, `key_present = false`, `offline_path = "<dir>"`.
4. **Restore from Removable Media (`root restore --from <dir>`)**: `storage_mode = "local"`, `key_present = true`.
5. **Migrate to Hardware Token (`root import-to-hardware --provider <p> [--remove-local]`)**: `storage_mode = "<p>"`, `hardware_provider = "<p>"`, `hardware_slot = "<slot>"`, `key_present = false` (if `--remove-local` or already offloaded).

---

## 2. Offline Root CA Storage Bundle Layout (`<offline-dir>/`)

When `homeca root offload --to <offline-dir>` is executed, the target directory is populated as a self-contained Root CA directory:

```text
<offline-dir>/
├── ca-meta.json           # Copy of Root CA metadata
├── openssl.cnf            # Copy of Root CA OpenSSL config (adjusted to <offline-dir> on use)
├── index.txt              # Synchronized OpenSSL database index
├── serial                 # Synchronized next hex serial number
├── crlnumber              # Synchronized next CRL number
├── private/               # Mode 0700 directory
│   └── ca.key.pem         # Mode 0600 Root CA private key (moved from local workspace)
└── certs/
    └── ca.crt.pem         # Mode 0644 Root CA certificate (copied from local workspace)
```

---

## 3. Intermediate Issuer Export Bundle Layout (`<export-dir>/`)

When `homeca intermediate export --name <ca-slug> --out-dir <export-dir>` is executed (note: `--out-dir` is optional when `--cert-manager` and `--manifest-out <file>` are provided for standalone manifest export):

```text
<export-dir>/
├── intermediate.crt.pem        # Mode 0644: Intermediate Signing CA certificate
├── intermediate.key.pem        # Mode 0600: Intermediate Signing CA private key (unencrypted by default; encrypted if --encrypt-key)
├── fullchain.pem               # Mode 0644: Ordered chain (intermediate -> upstream series intermediates -> Root CA by default; omits Root CA if --exclude-root)
├── ca.crt.pem                  # Mode 0644: Standalone Root CA certificate
├── intermediate.p12            # Mode 0600 (Optional): PKCS#12 bundle when --pkcs12 / --pfx is requested
└── cert-manager-issuer.yaml    # Mode 0600 (Optional): Kubernetes Secret + ClusterIssuer/Issuer manifest when --cert-manager is requested
```

---

## 4. Kubernetes `cert-manager` Manifest Schema (`cert-manager-issuer.yaml`)

Generated when `--cert-manager` is passed to `homeca intermediate export`:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: <secret-name>          # Default: <ca-slug>-ca-secret
  namespace: <namespace>       # Default: cert-manager (for ClusterIssuer) or default (for Issuer)
type: kubernetes.io/tls
data:
  tls.crt: <base64(fullchain.pem)>
  tls.key: <base64(unencrypted intermediate.key.pem)>
  ca.crt: <base64(root ca.crt.pem)>
---
apiVersion: cert-manager.io/v1
kind: <ClusterIssuer|Issuer>   # Default: ClusterIssuer
metadata:
  name: <issuer-name>          # Default: <ca-slug>-ca-issuer
  # namespace: <namespace>     # Included only when kind == Issuer
spec:
  ca:
    secretName: <secret-name>
```

---

## 5. Additional Structured Audit Log Actions (`$HOMECA_DIR/audit.jsonl`)

Extends the `audit.jsonl` event vocabulary from feature `001`:
- `root.offload`: Root CA key moved and state synced to external offline storage directory.
- `root.restore`: Root CA key restored from external offline storage directory.
- `root.hardware-init`: Root CA key generated on smart card / YubiKey hardware token.
- `root.hardware-import`: Root CA key imported onto smart card / YubiKey hardware token.
- `intermediate.export`: Intermediate CA signing bundle (and optional `cert-manager` manifest) exported for external issuer consumption.
