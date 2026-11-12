# CLI, Web, REST API & Container Contract: Feature 004

**Feature**: `004-web-ui-api-container`  
**Date**: 2026-11-12

---

## 1. CLI Contract (`serve` Subcommand)

Both `bin/homeca` (Bash) and `bin/homeca.ps1` (PowerShell) expose the `serve` subcommand to launch the Python web application and REST API server.

### Synopsis

```bash
homeca [--dir <path>] serve \
  [--host <ip>] \
  [--port <port>] \
  [--api-token <token>]
```

```powershell
homeca.ps1 [--dir <path>] serve `
  [--host <ip>] `
  [--port <port>] `
  [--api-token <token>]
```

### Options & Environment Variables

| Flag | Environment Variable | Default | Description |
| :--- | :--- | :--- | :--- |
| `--host <ip>` | `HOMECA_BIND_HOST` | `127.0.0.1` (`0.0.0.0` in Docker) | Bind IPv4/IPv6 address for HTTP server |
| `--port <port>` | `HOMECA_BIND_PORT` | `8080` | TCP port to listen on (`1`–`65535`) |
| `--api-token <token>` | `HOMECA_API_TOKEN` | *(empty / unset)* | Optional Bearer / API token required for mutating requests and private-key/PKCS#12 downloads |

### Exit Codes

| Exit Code | Constant | Meaning |
| :---: | :--- | :--- |
| `0` | `EXIT_SUCCESS` | Clean server shutdown (`SIGINT` / `SIGTERM`) |
| `1` | `EXIT_GENERAL_ERROR` | Runtime or port bind error |
| `2` | `EXIT_INVALID_ARGS` | Invalid `--port` or unknown flag |

---

## 2. REST API Contract (`/api/v1/...`)

### Authentication Header / Cookie Rules

When `HOMECA_API_TOKEN` / `--api-token` is set:
- Clients MAY authenticate using:
  - `Authorization: Bearer <token>`
  - `X-API-Key: <token>`
  - Cookie `homeca_token=<token>` (set via `POST /login` in the web UI)
- **Public Endpoints (No Auth Required)**:
  - `GET /api/v1/health`
  - `GET /enroll` and `GET /enroll/*` (`/enroll/ios.mobileconfig`, `/enroll/android/<id>.crt`, `/enroll/qr.svg`)
  - `GET /api/v1/enroll/*`
  - `GET /api/v1/cas/<id>/download?artifact=cert|chain`
  - `GET /api/v1/certs/<ca>/<name>/download?artifact=cert|chain|fullchain|fullchain-root`
  - `GET /api/v1/trust/java-keystore` (public CA truststore `.p12` with default `changeit` password)
- **Protected Endpoints (Auth Required when `HOMECA_API_TOKEN` is set; returns `401 Unauthorized` if missing/invalid)**:
  - All `POST` endpoints (`/api/v1/root/init`, `/api/v1/certs`, `/api/v1/certs/<ca>/<name>/renew`, `/api/v1/certs/<ca>/<name>/revoke`, `/api/v1/intermediates`, `/api/v1/trust/java-keystore`, web UI `POST /actions/*`)
  - Private key and PKCS#12 downloads: `GET /api/v1/certs/<ca>/<name>/download?artifact=key|p12`

### Endpoints

| Method & Path | Description | Status Codes |
| :--- | :--- | :--- |
| `GET /api/v1/health` | Returns server health, workspace initialization status (`"initialized": true/false`), and CA counts | `200 OK` |
| `POST /api/v1/root/init` | Initializes the Root CA when starting against an uninitialized workspace | `201 Created`, `401 Unauthorized`, `409 Conflict` |
| `GET /api/v1/cas` | Lists Root CA and all Intermediate CAs with status and expiration | `200 OK` |
| `GET /api/v1/cas/<ca_id>/download?artifact=cert\|chain` | Downloads CA PEM certificate or CA chain | `200 OK`, `404 Not Found` |
| `POST /api/v1/intermediates` | Creates a new Intermediate CA (or `PendingCSR` when `offline_csr: true`) | `201 Created`, `400 Bad Request`, `401 Unauthorized`, `409 Conflict` |
| `GET /api/v1/certs[?ca=<slug>&status=<status>]` | Lists issued leaf certificates with computed expiration status | `200 OK` |
| `GET /api/v1/renew/status[?expiring_within=<days>]` | Returns certificate renewal status array (matching `homeca --json renew status`) | `200 OK` |
| `POST /api/v1/certs` | Issues or idempotently ensures (`ensure: true`) a leaf certificate and returns metadata + inline PEM bundle (`cert_pem`, `chain_pem`, `fullchain_pem`, `fullchain_root_pem`, `key_pem`) | `200 OK` (existing/renewed), `201 Created` (created), `400 Bad Request`, `401 Unauthorized`, `409 Conflict` |
| `POST /api/v1/certs/<ca>/<name>/renew` | Renews an existing leaf certificate (`reuse_key`, `revoke_old`, `days`) | `200 OK`, `401 Unauthorized`, `404 Not Found` |
| `POST /api/v1/certs/<ca>/<name>/revoke` | Revokes an active leaf certificate (`reason`) and regenerates CRL | `200 OK`, `401 Unauthorized`, `404 Not Found` |
| `GET /api/v1/certs/<ca>/<name>/download?artifact=<type>` | Downloads `cert`, `chain`, `fullchain`, `fullchain-root`, `key`, or `p12` | `200 OK`, `401 Unauthorized`, `404 Not Found` |
| `GET /api/v1/trust/java-keystore` | Downloads a generated `.p12` Java truststore containing Root + active Intermediates | `200 OK` |
| `POST /api/v1/trust/java-keystore` | Generates and downloads a customized Java truststore/keystore (`.p12` or `.jks`) | `200 OK`, `401 Unauthorized` |

---

## 3. Web UI & Mobile Onboarding Contract

| Method & Path | Content-Type | Description |
| :--- | :--- | :--- |
| `GET /` | `text/html; charset=utf-8` | Main Web Dashboard: CA hierarchy table, Leaf certificate inventory with expiration badges, download links, and forms to request leaf or intermediate certificates (or initialize Root CA when workspace is uninitialized) |
| `POST /login` | `303 See Other` | Sets `homeca_token` session cookie when token auth is enabled |
| `POST /actions/root-init` | `303 See Other` | Web form handler to initialize Root CA when starting against an empty workspace |
| `POST /actions/cert-create` | `303 See Other` | Web form handler to issue a leaf certificate and redirect back to `/` |
| `POST /actions/cert-renew` | `303 See Other` | Web form handler to renew a leaf certificate |
| `POST /actions/cert-revoke` | `303 See Other` | Web form handler to revoke a leaf certificate |
| `POST /actions/intermediate-create` | `303 See Other` | Web form handler to create an Intermediate CA (online or `offline_csr`) |
| `GET /enroll` | `text/html; charset=utf-8` | Mobile & Device Trust Onboarding page with iOS `.mobileconfig` button, Android `.crt` buttons, SVG QR code, and platform instructions |
| `GET /enroll/ios.mobileconfig` | `application/x-apple-aspen-config` | Unified Apple Configuration Profile (XML Plist) containing Root CA + all active Intermediate CAs |
| `GET /enroll/android/<ca_id>.crt` | `application/x-x509-ca-cert` | Android-compatible CA certificate download (`root.crt`, `<int-slug>.crt`, or `bundle.crt`) |
| `GET /enroll/qr.svg` | `image/svg+xml` | Self-contained SVG QR code encoding the `/enroll` onboarding URL |

---

## 4. Docker Container Contract (`Dockerfile` & `compose.yaml`)

- **Volume Mount**: `/var/lib/homeca` (`ENV HOMECA_DIR=/var/lib/homeca`)
- **Exposed Port**: `8080` (`ENV HOMECA_BIND_HOST=0.0.0.0`, `ENV HOMECA_BIND_PORT=8080`)
- **Default Command**: `["homeca", "serve", "--host", "0.0.0.0", "--port", "8080"]`
- **CLI/TUI Access**: `docker exec -it <container> homeca ...` operates on the same `/var/lib/homeca` volume.
