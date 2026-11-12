# Quickstart & Validation Guide: Web Application, Automation API, Mobile Onboarding & Container Deployment

**Feature**: `004-web-ui-api-container`  
**Date**: 2026-11-12

---

## Prerequisites

- `bash`, `openssl`, `jq`, and `python3` (standard library only; no `pip install` needed)
- Optional: `docker` and `docker compose` for container deployment

---

## 1. Initialize Workspace via CLI and Launch the Web / API Server

```bash
export HOMECA_DIR="/tmp/homeca-quickstart-004"

# Initialize Root CA and an Intermediate CA using the primary CLI
./bin/homeca --non-interactive root init --cn "HomeLab Root CA" --no-encrypt
./bin/homeca --non-interactive intermediate init --name "int-homelab" --cn "HomeLab Issuing CA" --no-encrypt

# Start the web application and REST API server
export HOMECA_API_TOKEN="homelab-secret-token"
./bin/homeca serve --host 127.0.0.1 --port 8080
```

- Open `http://127.0.0.1:8080/` in a browser to view the CA hierarchy, certificate inventory, download links, and certificate request forms.

---

## 2. Mobile Device Onboarding (Android & iOS/iPadOS)

```bash
# 1. View the mobile onboarding page
curl -s http://127.0.0.1:8080/enroll | head -n 20

# 2. Download the Apple iOS/iPadOS/macOS Configuration Profile (.mobileconfig)
# Verify Content-Type: application/x-apple-aspen-config
curl -i -s http://127.0.0.1:8080/enroll/ios.mobileconfig | head -n 15

# 3. Download the Android CA Certificate (.crt)
# Verify Content-Type: application/x-x509-ca-cert
curl -i -s http://127.0.0.1:8080/enroll/android/root.crt | head -n 15

# 4. Fetch the SVG QR Code for the onboarding page
curl -s http://127.0.0.1:8080/enroll/qr.svg | head -n 5
```

---

## 3. Infrastructure Automation API (Ansible / Terraform / `curl`)

```bash
# 1. Idempotently request/ensure a server certificate via REST API
curl -s -X POST http://127.0.0.1:8080/api/v1/certs \
  -H "Authorization: Bearer homelab-secret-token" \
  -H "Content-Type: application/json" \
  -d '{
    "ca": "int-homelab",
    "name": "vault.home.arpa",
    "cn": "vault.home.arpa",
    "san": "DNS:vault.home.arpa,IP:10.0.10.20",
    "profile": "server",
    "days": 397,
    "ensure": true,
    "renew_within_days": 30
  }' | jq '{action, cert_id: .certificate.cert_id, status: .certificate.status}'

# 2. Re-run the exact same POST request (Ansible idempotency check)
# Returns HTTP 200 with "action": "existing" and the same serial + PEM bundle
curl -s -X POST http://127.0.0.1:8080/api/v1/certs \
  -H "Authorization: Bearer homelab-secret-token" \
  -H "Content-Type: application/json" \
  -d '{
    "ca": "int-homelab",
    "name": "vault.home.arpa",
    "cn": "vault.home.arpa",
    "san": "DNS:vault.home.arpa,IP:10.0.10.20",
    "profile": "server",
    "days": 397,
    "ensure": true
  }' | jq '{action, serial: .certificate.serial}'

# 3. Download fullchain.pem or private key directly
curl -s "http://127.0.0.1:8080/api/v1/certs/int-homelab/vault.home.arpa/download?artifact=fullchain"
curl -s -H "Authorization: Bearer homelab-secret-token" \
  "http://127.0.0.1:8080/api/v1/certs/int-homelab/vault.home.arpa/download?artifact=key"
```

---

## 4. Docker Container with Mounted Workspace Volume

```bash
# Run with Docker Compose (mounts ./ca-workspace to /var/lib/homeca inside container)
HOMECA_DIR="./ca-workspace" HOMECA_API_TOKEN="homelab-secret-token" docker compose up -d

# Interact via CLI inside the running container or directly on the host workspace
docker compose exec homeca homeca renew status --expiring-within 30
```
