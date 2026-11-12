# Phase 1 Data Model: Web Application, Automation API, Mobile Onboarding & Container Deployment

**Feature**: `004-web-ui-api-container`  
**Date**: 2026-11-12

---

## 1. Workspace Concurrency Lock (`$HOMECA_DIR/.homeca.lock`)

To guarantee safe coexistence between the primary CLI/TUI (`bin/homeca`, `bin/homeca.ps1`) and the web/API server (`lib/web/server.py`), all state-changing operations acquire an exclusive advisory lock on:

- **Lockfile Path**: `$HOMECA_DIR/.homeca.lock`
- **Mechanism**:
  - Python server: `fcntl.flock(fd, fcntl.LOCK_EX)` (POSIX) / `msvcrt.locking` (Windows) around every CLI subprocess invocation that mutates workspace state.
  - Bash CLI (`lib/bash/common.sh`): `flock` (when available) or atomic lock directory fallback in `homeca_exec_locked`.

---

## 2. REST API Entities & JSON Schemas (`/api/v1/...`)

### 2.1 CA Summary Entity (`CAInfo`)

Returned by `GET /api/v1/cas`:

```json
{
  "id": "int-homelab",
  "type": "intermediate",
  "cn": "HomeCA Homelab Signing CA",
  "parent_id": "root",
  "status": "Active",
  "pathlen": 0,
  "storage_mode": "local",
  "serial": "1000",
  "not_before": "2026-11-12T00:00:00Z",
  "not_after": "2036-11-09T00:00:00Z",
  "cert_path": "intermediates/int-homelab/certs/intermediate.crt.pem",
  "chain_path": "intermediates/int-homelab/certs/chain.pem",
  "downloads": {
    "cert": "/api/v1/cas/int-homelab/download?artifact=cert",
    "chain": "/api/v1/cas/int-homelab/download?artifact=chain",
    "android_crt": "/enroll/android/int-homelab.crt"
  }
}
```

- **Validation & State Transitions**:
  - `type`: `"root"` | `"intermediate"`
  - `status`: `"Active"` | `"PendingCSR"` | `"Revoked"`
  - `storage_mode` (Root CA): `"local"` | `"offline-media"` | `"hardware"`

### 2.2 Certificate Inventory & Expiration Entity (`CertificateRecord`)

Returned by `GET /api/v1/certs` and `GET /api/v1/renew/status`:

```json
{
  "cert_id": "int-homelab:1000",
  "ca_id": "int-homelab",
  "serial": "1000",
  "slug": "grafana.home.arpa",
  "subject_cn": "grafana.home.arpa",
  "sans": ["DNS:grafana.home.arpa", "IP:192.168.1.50"],
  "profile": "server",
  "not_before": "2026-11-12T14:00:00Z",
  "not_after": "2027-12-14T14:00:00Z",
  "status": "Active",
  "effective_status": "Active",
  "days_remaining": 397,
  "downloads": {
    "cert": "/api/v1/certs/int-homelab/grafana.home.arpa/download?artifact=cert",
    "chain": "/api/v1/certs/int-homelab/grafana.home.arpa/download?artifact=chain",
    "fullchain": "/api/v1/certs/int-homelab/grafana.home.arpa/download?artifact=fullchain",
    "fullchain_root": "/api/v1/certs/int-homelab/grafana.home.arpa/download?artifact=fullchain-root",
    "key": "/api/v1/certs/int-homelab/grafana.home.arpa/download?artifact=key",
    "p12": "/api/v1/certs/int-homelab/grafana.home.arpa/download?artifact=p12"
  }
}
```

### 2.3 Idempotent Certificate Request Payload (`CertEnsureRequest` & `CertEnsureResponse`)

Used by Ansible, Terraform, and API clients at `POST /api/v1/certs`:

**Request**:
```json
{
  "ca": "int-homelab",
  "name": "grafana.home.arpa",
  "cn": "grafana.home.arpa",
  "san": "DNS:grafana.home.arpa,IP:192.168.1.50",
  "profile": "server",
  "days": 397,
  "ensure": true,
  "renew_within_days": 30,
  "pkcs12": true,
  "pkcs12_pass": ""
}
```

**Response (`201 Created` or `200 OK`)**:
```json
{
  "action": "created",
  "certificate": {
    "cert_id": "int-homelab:1000",
    "ca_id": "int-homelab",
    "serial": "1000",
    "slug": "grafana.home.arpa",
    "subject_cn": "grafana.home.arpa",
    "sans": ["DNS:grafana.home.arpa", "IP:192.168.1.50"],
    "profile": "server",
    "not_before": "2026-11-12T14:00:00Z",
    "not_after": "2027-12-14T14:00:00Z",
    "status": "Active",
    "effective_status": "Active"
  },
  "artifacts": {
    "cert_pem": "-----BEGIN CERTIFICATE-----\n...",
    "chain_pem": "-----BEGIN CERTIFICATE-----\n...",
    "fullchain_pem": "-----BEGIN CERTIFICATE-----\n...",
    "fullchain_root_pem": "-----BEGIN CERTIFICATE-----\n...",
    "key_pem": "-----BEGIN PRIVATE KEY-----\n..."
  }
}
```

### 2.4 Intermediate CA Request Payload (`IntermediateCreateRequest`)

Used at `POST /api/v1/intermediates`:

```json
{
  "name": "int-k8s",
  "cn": "HomeCA Kubernetes Signing CA",
  "parent": "root",
  "pathlen": 0,
  "days": 1825,
  "offline_csr": false
}
```

- When `offline_csr: true` (or when Root CA is in `offline-media`/`hardware` mode and `offline_csr: true` is passed), creates a `PendingCSR` Intermediate CA and returns `csr_pem` in the response.
- When `offline_csr: false` and Root CA key is offline, returns `409 Conflict` with a message explaining that the Root CA private key is offline and suggesting `offline_csr: true`.

---

## 3. Mobile Onboarding Profile Entity (`AppleMobileConfig`)

Generated dynamically by `GET /enroll/ios.mobileconfig` and `GET /api/v1/enroll/ios.mobileconfig`:

- **MIME Type**: `application/x-apple-aspen-config`
- **Format**: Apple XML Property List (`plist` version `1.0`)
- **Top-Level Fields**:
  - `PayloadDisplayName`: `"HomeCA Trust Profile (<Root CN>)"`
  - `PayloadIdentifier`: `"arpa.home.homeca.trustprofile"`
  - `PayloadType`: `"Configuration"`
  - `PayloadUUID`: Deterministic UUIDv5 derived from Root CA serial/subject
  - `PayloadVersion`: `1`
  - `PayloadContent`: Array of certificate payloads:
    - Root CA entry: `PayloadType = "com.apple.security.root"`, `PayloadContent = <raw DER bytes of Root CA>`
    - Active Intermediate CA entries: `PayloadType = "com.apple.security.pkcs1"`, `PayloadContent = <raw DER bytes of Intermediate CA>`

---

## 4. Audit Log Events (`$HOMECA_DIR/audit.jsonl`)

In addition to the underlying CLI audit events (`cert.create`, `cert.renew`, `cert.revoke`, `intermediate.init`), the web/API server records:
- `web.serve.start`: Server startup with bind address, port, and auth mode (`token` vs `none`).
- `api.auth.failed`: Rejected unauthenticated/unauthorized request (`401`/`403`) with client IP and target endpoint.
