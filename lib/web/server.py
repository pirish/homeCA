#!/usr/bin/env python3
"""
HomeCA Web Application, Automation REST API & Mobile Onboarding Server.
Uses only Python 3 standard library modules and delegates mutating operations
to the canonical HomeCA CLI (`bin/homeca`) under an exclusive workspace lock.
"""

from contextlib import contextmanager
from datetime import datetime, timezone
from http.cookies import SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Dict, Iterator, List, Optional, Tuple
from urllib.parse import parse_qs, urlparse
import argparse
import base64
import html
import hmac
import json
import os
import plistlib
import signal
import subprocess
import sys
import tempfile
import uuid

try:
    import fcntl
except ImportError:  # pragma: no cover (Windows fallback)
    fcntl = None  # type: ignore

SCRIPT_DIR = os.path.dirname(os.path.realpath(__file__))
REPO_ROOT = os.path.abspath(os.path.join(SCRIPT_DIR, "..", ".."))
if SCRIPT_DIR not in sys.path:
    sys.path.insert(0, SCRIPT_DIR)

from qrcode_svg import generate_qr_svg  # noqa: E402


def verify_auth_token(provided: Optional[str], expected: Optional[str]) -> bool:
    """Constant-time token verification. When expected is empty/None, auth is not required."""
    if not expected:
        return True
    if not provided:
        return False
    return hmac.compare_digest(provided.encode("utf-8"), expected.encode("utf-8"))


def pem_to_der(pem_text: str) -> bytes:
    """Extract the first PEM CERTIFICATE block and decode it to raw DER bytes."""
    lines: List[str] = []
    in_cert = False
    for raw_line in pem_text.splitlines():
        line = raw_line.strip()
        if line == "-----BEGIN CERTIFICATE-----":
            in_cert = True
            lines = []
        elif line == "-----END CERTIFICATE-----":
            if in_cert:
                return base64.b64decode("".join(lines))
        elif in_cert:
            lines.append(line)
    raise ValueError("No valid PEM certificate block found")


@contextmanager
def workspace_lock(workspace_dir: str) -> Iterator[None]:
    """Acquire an exclusive advisory lock on $HOMECA_DIR/.homeca.lock."""
    os.makedirs(workspace_dir, exist_ok=True)
    lock_path = os.path.join(workspace_dir, ".homeca.lock")
    fd = os.open(lock_path, os.O_CREAT | os.O_RDWR, 0o600)
    locked = False
    try:
        if fcntl is not None and os.environ.get("HOMECA_LOCK_HELD") != "1":
            fcntl.flock(fd, fcntl.LOCK_EX)
            locked = True
        yield
    finally:
        try:
            if locked and fcntl is not None:
                fcntl.flock(fd, fcntl.LOCK_UN)
        finally:
            os.close(fd)


def append_audit_event(
    workspace_dir: str,
    action: str,
    ca_id: str = "system",
    serial: str = "NONE",
    subject: str = "",
    outcome: str = "success",
    details: str = "",
) -> None:
    """Append a structured JSONL audit event to $HOMECA_DIR/audit.jsonl."""
    os.makedirs(workspace_dir, exist_ok=True)
    audit_path = os.path.join(workspace_dir, "audit.jsonl")
    ts = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    entry = {
        "timestamp": ts,
        "action": action,
        "ca_id": ca_id,
        "serial": serial,
        "subject": subject,
        "outcome": outcome,
        "details": details,
    }
    with open(audit_path, "a", encoding="utf-8") as f:
        f.write(json.dumps(entry, separators=(",", ":")) + "\n")


def read_json_file(path: str, default: Any = None) -> Any:
    if not os.path.isfile(path):
        return default
    try:
        with open(path, "r", encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return default


def read_text_file(path: str) -> Optional[str]:
    if not os.path.isfile(path):
        return None
    with open(path, "r", encoding="utf-8") as f:
        return f.read()


def read_binary_file(path: str) -> Optional[bytes]:
    if not os.path.isfile(path):
        return None
    with open(path, "rb") as f:
        return f.read()


def compute_days_remaining(not_after_str: str) -> int:
    if not not_after_str:
        return 0
    try:
        s = not_after_str.strip()
        if s.endswith("Z"):
            s = s[:-1] + "+00:00"
        dt = datetime.fromisoformat(s)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        now = datetime.now(timezone.utc)
        delta = dt - now
        return int(delta.total_seconds() // 86400)
    except Exception:
        return 365


def get_ca_list(workspace_dir: str) -> List[Dict[str, Any]]:
    """Return Root CA and all Intermediate CAs from workspace metadata."""
    cas: List[Dict[str, Any]] = []
    root_meta_path = os.path.join(workspace_dir, "root", "ca-meta.json")
    root_meta = read_json_file(root_meta_path)
    if isinstance(root_meta, dict):
        cas.append(
            {
                "id": "root",
                "type": "root",
                "cn": root_meta.get("cn") or root_meta.get("subject", "Root CA"),
                "subject": root_meta.get("subject", ""),
                "parent_id": None,
                "status": root_meta.get("status", "Active"),
                "pathlen": root_meta.get("pathlen"),
                "storage_mode": root_meta.get("storage_mode", "local"),
                "serial": root_meta.get("serial", "1000"),
                "not_before": root_meta.get("not_before", ""),
                "not_after": root_meta.get("not_after", ""),
                "cert_path": "root/certs/ca.crt.pem",
                "chain_path": "root/certs/ca.crt.pem",
                "downloads": {
                    "cert": "/api/v1/cas/root/download?artifact=cert",
                    "chain": "/api/v1/cas/root/download?artifact=chain",
                    "android_crt": "/enroll/android/root.crt",
                },
            }
        )

    ints_dir = os.path.join(workspace_dir, "intermediates")
    if os.path.isdir(ints_dir):
        for slug in sorted(os.listdir(ints_dir)):
            meta_path = os.path.join(ints_dir, slug, "ca-meta.json")
            im = read_json_file(meta_path)
            if isinstance(im, dict):
                ca_id = im.get("id", slug)
                cas.append(
                    {
                        "id": ca_id,
                        "type": "intermediate",
                        "cn": im.get("cn") or im.get("subject", ca_id),
                        "subject": im.get("subject", ""),
                        "parent_id": im.get("parent_id", "root"),
                        "status": im.get("status", "Active"),
                        "pathlen": im.get("pathlen", 0),
                        "storage_mode": im.get("storage_mode", "local"),
                        "serial": im.get("serial", "NONE"),
                        "not_before": im.get("not_before", ""),
                        "not_after": im.get("not_after", ""),
                        "cert_path": f"intermediates/{ca_id}/certs/intermediate.crt.pem",
                        "chain_path": f"intermediates/{ca_id}/certs/chain.pem",
                        "downloads": {
                            "cert": f"/api/v1/cas/{ca_id}/download?artifact=cert",
                            "chain": f"/api/v1/cas/{ca_id}/download?artifact=chain",
                            "android_crt": f"/enroll/android/{ca_id}.crt",
                        },
                    }
                )
    return cas


def get_cert_list(
    workspace_dir: str,
    expiring_within: int = 30,
    ca_filter: Optional[str] = None,
    status_filter: Optional[str] = None,
) -> List[Dict[str, Any]]:
    """Return issued leaf certificates with computed effective_status and download URLs."""
    inv_path = os.path.join(workspace_dir, "inventory.json")
    inv = read_json_file(inv_path, default={"items": []})
    items = inv.get("items", []) if isinstance(inv, dict) else []
    results: List[Dict[str, Any]] = []
    for raw in items:
        if not isinstance(raw, dict):
            continue
        item = dict(raw)
        ca_id = item.get("ca_id", "")
        slug = item.get("slug", "")
        status = item.get("status", "Active")
        days_rem = compute_days_remaining(item.get("not_after", ""))
        if status == "Revoked":
            eff = "Revoked"
        elif days_rem < 0:
            eff = "Expired"
        elif days_rem <= expiring_within:
            eff = "ExpiringSoon"
        else:
            eff = "Active"
        item["effective_status"] = eff
        item["days_remaining"] = days_rem
        item["downloads"] = {
            "cert": f"/api/v1/certs/{ca_id}/{slug}/download?artifact=cert",
            "chain": f"/api/v1/certs/{ca_id}/{slug}/download?artifact=chain",
            "fullchain": f"/api/v1/certs/{ca_id}/{slug}/download?artifact=fullchain",
            "fullchain_root": f"/api/v1/certs/{ca_id}/{slug}/download?artifact=fullchain-root",
            "key": f"/api/v1/certs/{ca_id}/{slug}/download?artifact=key",
            "p12": f"/api/v1/certs/{ca_id}/{slug}/download?artifact=p12",
        }
        if ca_filter and ca_id != ca_filter:
            continue
        if status_filter and eff != status_filter and status != status_filter:
            continue
        results.append(item)
    return results


def build_apple_mobileconfig(workspace_dir: str) -> bytes:
    """
    Build a unified Apple Configuration Profile (.mobileconfig XML Plist) containing
    the Root CA (com.apple.security.root) and all Active Intermediate CAs (com.apple.security.pkcs1).
    """
    cas = get_ca_list(workspace_dir)
    root_entries = [c for c in cas if c["type"] == "root"]
    if not root_entries:
        raise FileNotFoundError("Root CA is not initialized in workspace")

    payload_content: List[Dict[str, Any]] = []
    root_cn = "HomeCA Root Authority"

    for ca in cas:
        if ca.get("status") != "Active":
            continue
        ca_id = ca["id"]
        if ca["type"] == "root":
            root_cn = ca.get("cn") or root_cn
            cert_file = os.path.join(workspace_dir, "root", "certs", "ca.crt.pem")
            payload_type = "com.apple.security.root"
            display_name = f"HomeCA Root CA ({ca.get('cn', 'root')})"
        else:
            cert_file = os.path.join(workspace_dir, "intermediates", ca_id, "certs", "intermediate.crt.pem")
            payload_type = "com.apple.security.pkcs1"
            display_name = f"HomeCA Intermediate CA ({ca.get('cn', ca_id)})"

        pem_text = read_text_file(cert_file)
        if not pem_text:
            continue
        der_bytes = pem_to_der(pem_text)
        cert_uuid = str(uuid.uuid5(uuid.NAMESPACE_DNS, f"homeca.cert.{ca_id}.{ca.get('serial', '0')}"))
        payload_content.append(
            {
                "PayloadCertificateFileName": f"homeca-{ca_id}.cer",
                "PayloadContent": der_bytes,
                "PayloadDescription": f"Installs {display_name}",
                "PayloadDisplayName": display_name,
                "PayloadIdentifier": f"arpa.home.homeca.cert.{ca_id}",
                "PayloadType": payload_type,
                "PayloadUUID": cert_uuid,
                "PayloadVersion": 1,
            }
        )

    profile_uuid = str(uuid.uuid5(uuid.NAMESPACE_DNS, f"homeca.profile.{root_cn}"))
    profile = {
        "PayloadContent": payload_content,
        "PayloadDescription": "Installs HomeCA Root and Intermediate Certificate Authority trust anchors.",
        "PayloadDisplayName": f"HomeCA Trust Profile ({root_cn})",
        "PayloadIdentifier": "arpa.home.homeca.trustprofile",
        "PayloadOrganization": "HomeCA",
        "PayloadRemovalDisallowed": False,
        "PayloadType": "Configuration",
        "PayloadUUID": profile_uuid,
        "PayloadVersion": 1,
    }
    return plistlib.dumps(profile, fmt=plistlib.FMT_XML)


def run_homeca_cli(workspace_dir: str, homeca_bin: str, args: List[str]) -> Tuple[int, str, str]:
    """Run bin/homeca under the exclusive workspace lock."""
    with workspace_lock(workspace_dir):
        env = os.environ.copy()
        env["HOMECA_DIR"] = workspace_dir
        env["HOMECA_LOCK_HELD"] = "1"
        cmd = [homeca_bin, "--dir", workspace_dir, "--non-interactive"] + args
        proc = subprocess.run(cmd, env=env, capture_output=True, text=True)
        return proc.returncode, proc.stdout, proc.stderr


def load_cert_artifacts(workspace_dir: str, homeca_bin: str, ca_id: str, slug: str) -> Dict[str, str]:
    """Read PEM artifacts for a leaf certificate, generating chain bundles if needed."""
    issued_dir = os.path.join(workspace_dir, "intermediates", ca_id, "issued", slug)
    cert_path = os.path.join(issued_dir, "certs", f"{slug}.crt.pem")
    fc_path = os.path.join(issued_dir, "certs", f"{slug}.fullchain.pem")
    fcr_path = os.path.join(issued_dir, "certs", f"{slug}.fullchain-root.pem")
    key_path = os.path.join(issued_dir, "private", f"{slug}.key.pem")
    chain_path = os.path.join(workspace_dir, "intermediates", ca_id, "certs", "chain.pem")

    if os.path.isfile(cert_path) and (not os.path.isfile(fc_path) or not os.path.isfile(fcr_path)):
        run_homeca_cli(workspace_dir, homeca_bin, ["cert", "export-chain", "--ca", ca_id, "--name", slug, "--include-root"])

    return {
        "cert_pem": read_text_file(cert_path) or "",
        "chain_pem": read_text_file(chain_path) or "",
        "fullchain_pem": read_text_file(fc_path) or "",
        "fullchain_root_pem": read_text_file(fcr_path) or "",
        "key_pem": read_text_file(key_path) or "",
    }


def find_latest_cert_record(workspace_dir: str, ca_id: str, slug: str) -> Optional[Dict[str, Any]]:
    certs = get_cert_list(workspace_dir, ca_filter=ca_id)
    matches = [c for c in certs if c.get("slug") == slug]
    if not matches:
        return None
    active_matches = [c for c in matches if c.get("status") == "Active"]
    if active_matches:
        return active_matches[-1]
    return matches[-1]


class HomeCaRequestHandler(BaseHTTPRequestHandler):
    server_version = "HomeCAHTTP/1.0"

    def log_message(self, fmt: str, *args: Any) -> None:
        sys.stderr.write("[HTTP] %s - %s\n" % (self.address_string(), fmt % args))

    @property
    def workspace_dir(self) -> str:
        return self.server.workspace_dir  # type: ignore[attr-defined]

    @property
    def homeca_bin(self) -> str:
        return self.server.homeca_bin  # type: ignore[attr-defined]

    @property
    def api_token(self) -> Optional[str]:
        return self.server.api_token  # type: ignore[attr-defined]

    def _extract_request_token(self) -> Optional[str]:
        auth_hdr = self.headers.get("Authorization", "")
        if auth_hdr.lower().startswith("bearer "):
            return auth_hdr[7:].strip()
        api_key = self.headers.get("X-API-Key", "")
        if api_key:
            return api_key.strip()
        cookie_hdr = self.headers.get("Cookie", "")
        if cookie_hdr:
            cookie = SimpleCookie()
            cookie.load(cookie_hdr)
            if "homeca_token" in cookie:
                return cookie["homeca_token"].value
        return None

    def _require_auth(self) -> bool:
        expected = self.api_token
        if not expected:
            return True
        provided = self._extract_request_token()
        if verify_auth_token(provided, expected):
            return True
        append_audit_event(
            self.workspace_dir,
            action="api.auth.failed",
            ca_id="system",
            outcome="failure",
            details=f"path={self.path} client={self.client_address[0]}",
        )
        self._send_json(401, {"error": "Unauthorized: valid Bearer token or X-API-Key required"})
        return False

    def _send_json(self, status: int, payload: Any) -> None:
        body = (json.dumps(payload, indent=2) + "\n").encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _send_bytes(
        self,
        status: int,
        data: bytes,
        content_type: str,
        filename: Optional[str] = None,
    ) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        if filename:
            self.send_header("Content-Disposition", f'attachment; filename="{filename}"')
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _send_redirect(self, location: str = "/", set_cookie: Optional[str] = None) -> None:
        self.send_response(303)
        self.send_header("Location", location)
        if set_cookie:
            self.send_header("Set-Cookie", set_cookie)
        self.end_headers()

    def _read_body_bytes(self) -> bytes:
        length = int(self.headers.get("Content-Length", "0") or "0")
        return self.rfile.read(length) if length > 0 else b""

    def _read_json_body(self) -> Dict[str, Any]:
        raw = self._read_body_bytes()
        if not raw:
            return {}
        try:
            data = json.loads(raw.decode("utf-8"))
            return data if isinstance(data, dict) else {}
        except Exception:
            return {}

    def _read_form_body(self) -> Dict[str, str]:
        raw = self._read_body_bytes().decode("utf-8", errors="replace")
        parsed = parse_qs(raw, keep_blank_values=True)
        return {k: (v[0] if v else "") for k, v in parsed.items()}

    # ------------------------------------------------------------------
    # GET Routing
    # ------------------------------------------------------------------
    def do_GET(self) -> None:
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/") or "/"
        query = parse_qs(parsed.query)

        if path == "/":
            self._handle_dashboard_html(query)
            return
        if path in ("/enroll", "/mobile"):
            self._handle_enroll_html()
            return
        if path in ("/enroll/ios.mobileconfig", "/api/v1/enroll/ios.mobileconfig"):
            self._handle_ios_mobileconfig()
            return
        if path in ("/enroll/qr.svg", "/api/v1/enroll/qr.svg"):
            self._handle_enroll_qr_svg()
            return
        if path.startswith("/enroll/android/") or path.startswith("/api/v1/enroll/android/"):
            target = path.split("/android/", 1)[1]
            self._handle_android_cert(target)
            return
        if path == "/api/v1/health":
            cas = get_ca_list(self.workspace_dir)
            initialized = any(c["type"] == "root" for c in cas)
            self._send_json(
                200,
                {
                    "status": "ok",
                    "initialized": initialized,
                    "ca_count": len(cas),
                    "auth_required": bool(self.api_token),
                },
            )
            return
        if path == "/api/v1/cas":
            self._send_json(200, get_ca_list(self.workspace_dir))
            return
        if path.startswith("/api/v1/cas/") and path.endswith("/download"):
            parts = path.strip("/").split("/")
            # ['api', 'v1', 'cas', '<ca_id>', 'download']
            if len(parts) == 5:
                ca_id = parts[3]
                artifact = (query.get("artifact") or ["cert"])[0]
                self._handle_ca_download(ca_id, artifact)
                return
        if path == "/api/v1/certs":
            ca_f = (query.get("ca") or [None])[0]
            st_f = (query.get("status") or [None])[0]
            exp_days = int((query.get("expiring_within") or ["30"])[0])
            self._send_json(
                200,
                get_cert_list(self.workspace_dir, expiring_within=exp_days, ca_filter=ca_f, status_filter=st_f),
            )
            return
        if path == "/api/v1/renew/status":
            exp_days = int((query.get("expiring_within") or ["30"])[0])
            self._send_json(200, get_cert_list(self.workspace_dir, expiring_within=exp_days))
            return
        if path.startswith("/api/v1/certs/") and path.endswith("/download"):
            parts = path.strip("/").split("/")
            # ['api', 'v1', 'certs', '<ca_id>', '<slug>', 'download']
            if len(parts) == 6:
                ca_id, slug = parts[3], parts[4]
                artifact = (query.get("artifact") or ["cert"])[0]
                self._handle_cert_download(ca_id, slug, artifact)
                return
        if path == "/api/v1/trust/java-keystore":
            self._handle_java_keystore_download(storepass="changeit", fmt="pkcs12")
            return

        self._send_json(404, {"error": f"Endpoint not found: {path}"})

    # ------------------------------------------------------------------
    # POST Routing
    # ------------------------------------------------------------------
    def do_POST(self) -> None:
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/") or "/"

        if path == "/login":
            form = self._read_form_body()
            tok = form.get("token", "")
            self._send_redirect("/", set_cookie=f"homeca_token={tok}; Path=/; HttpOnly; SameSite=Lax")
            return

        if not self._require_auth():
            return

        if path == "/api/v1/root/init":
            self._handle_api_root_init()
            return
        if path == "/api/v1/intermediates":
            self._handle_api_intermediate_create()
            return
        if path == "/api/v1/certs":
            self._handle_api_cert_ensure()
            return
        if path.startswith("/api/v1/certs/") and path.endswith("/renew"):
            parts = path.strip("/").split("/")
            if len(parts) == 6:
                self._handle_api_cert_renew(parts[3], parts[4])
                return
        if path.startswith("/api/v1/certs/") and path.endswith("/revoke"):
            parts = path.strip("/").split("/")
            if len(parts) == 6:
                self._handle_api_cert_revoke(parts[3], parts[4])
                return
        if path == "/api/v1/trust/java-keystore":
            body = self._read_json_body()
            storepass = str(body.get("storepass") or "changeit")
            fmt = str(body.get("format") or "pkcs12")
            self._handle_java_keystore_download(storepass=storepass, fmt=fmt)
            return

        # Web UI Form Actions
        if path == "/actions/root-init":
            form = self._read_form_body()
            cn = form.get("cn", "HomeCA Root Authority")
            org = form.get("org", "HomeCA")
            country = form.get("country", "US")
            run_homeca_cli(
                self.workspace_dir,
                self.homeca_bin,
                ["root", "init", "--cn", cn, "--org", org, "--country", country, "--no-encrypt"],
            )
            self._send_redirect("/")
            return
        if path == "/actions/intermediate-create":
            form = self._read_form_body()
            name = form.get("name", "").strip()
            cn = form.get("cn", name).strip()
            parent = form.get("parent", "root").strip() or "root"
            pathlen = form.get("pathlen", "0").strip() or "0"
            offline_csr = form.get("offline_csr", "") in ("1", "true", "on")
            args = ["intermediate", "init", "--name", name, "--cn", cn, "--parent", parent, "--pathlen", pathlen, "--no-encrypt"]
            if offline_csr:
                args.append("--offline-csr")
            run_homeca_cli(self.workspace_dir, self.homeca_bin, args)
            self._send_redirect("/")
            return
        if path == "/actions/cert-create":
            form = self._read_form_body()
            ca = form.get("ca", "").strip()
            name = form.get("name", "").strip()
            cn = form.get("cn", name).strip() or name
            san = form.get("san", f"DNS:{cn}").strip()
            profile = form.get("profile", "server").strip() or "server"
            days = form.get("days", "397").strip() or "397"
            run_homeca_cli(
                self.workspace_dir,
                self.homeca_bin,
                [
                    "cert",
                    "create",
                    "--ca",
                    ca,
                    "--name",
                    name,
                    "--cn",
                    cn,
                    "--san",
                    san,
                    "--profile",
                    profile,
                    "--days",
                    days,
                    "--full-chain",
                    "--include-root",
                    "--pkcs12",
                    "--pkcs12-pass",
                    "",
                ],
            )
            self._send_redirect("/")
            return
        if path == "/actions/cert-renew":
            form = self._read_form_body()
            ca = form.get("ca", "").strip()
            name = form.get("name", "").strip()
            run_homeca_cli(
                self.workspace_dir,
                self.homeca_bin,
                ["cert", "renew", "--ca", ca, "--name", name, "--full-chain", "--include-root"],
            )
            self._send_redirect("/")
            return
        if path == "/actions/cert-revoke":
            form = self._read_form_body()
            ca = form.get("ca", "").strip()
            name = form.get("name", "").strip()
            reason = form.get("reason", "unspecified").strip() or "unspecified"
            run_homeca_cli(
                self.workspace_dir,
                self.homeca_bin,
                ["cert", "revoke", "--ca", ca, "--name", name, "--reason", reason],
            )
            self._send_redirect("/")
            return

        self._send_json(404, {"error": f"Endpoint not found: {path}"})

    # ------------------------------------------------------------------
    # Handlers: API Operations
    # ------------------------------------------------------------------
    def _handle_api_root_init(self) -> None:
        root_meta_path = os.path.join(self.workspace_dir, "root", "ca-meta.json")
        if os.path.isfile(root_meta_path):
            self._send_json(409, {"error": "Root CA is already initialized"})
            return
        body = self._read_json_body()
        cn = str(body.get("cn") or "HomeCA Root Authority")
        org = str(body.get("org") or "HomeCA")
        country = str(body.get("country") or "US")
        days = str(body.get("days") or "3650")
        rc, out, err = run_homeca_cli(
            self.workspace_dir,
            self.homeca_bin,
            ["root", "init", "--cn", cn, "--org", org, "--country", country, "--days", days, "--no-encrypt"],
        )
        if rc != 0:
            self._send_json(400, {"error": err.strip() or out.strip() or "Failed to initialize Root CA"})
            return
        cas = [c for c in get_ca_list(self.workspace_dir) if c["type"] == "root"]
        self._send_json(201, cas[0] if cas else {"id": "root", "status": "Active"})

    def _handle_api_intermediate_create(self) -> None:
        body = self._read_json_body()
        name = str(body.get("name") or "").strip()
        cn = str(body.get("cn") or name).strip()
        parent = str(body.get("parent") or "root").strip()
        pathlen = str(body.get("pathlen", 0))
        days = str(body.get("days") or "1825")
        offline_csr = bool(body.get("offline_csr", False))

        if not name or not cn:
            self._send_json(400, {"error": "Both 'name' and 'cn' are required"})
            return

        # Enforce Constitution Principle IV: check if Root CA key is offline when online signing is requested
        if parent == "root" and not offline_csr:
            root_meta = read_json_file(os.path.join(self.workspace_dir, "root", "ca-meta.json"), default={})
            root_key = os.path.join(self.workspace_dir, "root", "private", "ca.key.pem")
            storage_mode = root_meta.get("storage_mode", "local") if isinstance(root_meta, dict) else "local"
            if storage_mode in ("offline-media", "hardware") or not os.path.isfile(root_key):
                self._send_json(
                    409,
                    {
                        "error": "Root CA private key is offline. Pass 'offline_csr': true to generate a PendingCSR Intermediate CA."
                    },
                )
                return

        args = [
            "intermediate",
            "init",
            "--name",
            name,
            "--cn",
            cn,
            "--parent",
            parent,
            "--pathlen",
            pathlen,
            "--days",
            days,
            "--no-encrypt",
        ]
        if offline_csr:
            args.append("--offline-csr")

        rc, out, err = run_homeca_cli(self.workspace_dir, self.homeca_bin, args)
        if rc != 0:
            status_code = 409 if rc == 3 else 400
            self._send_json(status_code, {"error": err.strip() or out.strip() or "Failed to create Intermediate CA"})
            return

        cas = [c for c in get_ca_list(self.workspace_dir) if c["id"] == name]
        resp: Dict[str, Any] = cas[0] if cas else {"id": name, "status": "PendingCSR" if offline_csr else "Active"}
        if offline_csr:
            csr_file = os.path.join(self.workspace_dir, "intermediates", name, "csr", "intermediate.csr.pem")
            resp["csr_pem"] = read_text_file(csr_file) or ""
        self._send_json(201, resp)

    def _handle_api_cert_ensure(self) -> None:
        body = self._read_json_body()
        ca = str(body.get("ca") or "").strip()
        name = str(body.get("name") or body.get("cn") or "").strip()
        cn = str(body.get("cn") or name).strip()
        san = str(body.get("san") or f"DNS:{cn}").strip()
        profile = str(body.get("profile") or "server").strip()
        days = str(body.get("days") or "397").strip()
        ensure = bool(body.get("ensure", True))
        renew_within_days = int(body.get("renew_within_days") or 0)
        pkcs12_pass = str(body.get("pkcs12_pass") or "")

        if not ca or not name:
            self._send_json(400, {"error": "Both 'ca' and 'name' are required"})
            return

        existing = find_latest_cert_record(self.workspace_dir, ca, name)
        if ensure and existing and existing.get("status") == "Active":
            days_rem = int(existing.get("days_remaining", 365))
            if renew_within_days > 0 and days_rem <= renew_within_days:
                rc, out, err = run_homeca_cli(
                    self.workspace_dir,
                    self.homeca_bin,
                    [
                        "cert",
                        "renew",
                        "--ca",
                        ca,
                        "--name",
                        name,
                        "--days",
                        days,
                        "--full-chain",
                        "--include-root",
                        "--pkcs12",
                        "--pkcs12-pass",
                        pkcs12_pass,
                    ],
                )
                if rc != 0:
                    self._send_json(400, {"error": err.strip() or out.strip() or "Failed to renew certificate"})
                    return
                updated = find_latest_cert_record(self.workspace_dir, ca, name)
                artifacts = load_cert_artifacts(self.workspace_dir, self.homeca_bin, ca, name)
                self._send_json(200, {"action": "renewed", "certificate": updated, "artifacts": artifacts})
                return

            artifacts = load_cert_artifacts(self.workspace_dir, self.homeca_bin, ca, name)
            self._send_json(200, {"action": "existing", "certificate": existing, "artifacts": artifacts})
            return

        args = [
            "cert",
            "create",
            "--ca",
            ca,
            "--name",
            name,
            "--cn",
            cn,
            "--san",
            san,
            "--profile",
            profile,
            "--days",
            days,
            "--full-chain",
            "--include-root",
            "--pkcs12",
            "--pkcs12-pass",
            pkcs12_pass,
        ]
        rc, out, err = run_homeca_cli(self.workspace_dir, self.homeca_bin, args)
        if rc != 0:
            status_code = 409 if rc == 3 else 400
            self._send_json(status_code, {"error": err.strip() or out.strip() or "Failed to create certificate"})
            return

        created = find_latest_cert_record(self.workspace_dir, ca, name)
        artifacts = load_cert_artifacts(self.workspace_dir, self.homeca_bin, ca, name)
        self._send_json(201, {"action": "created", "certificate": created, "artifacts": artifacts})

    def _handle_api_cert_renew(self, ca_id: str, slug: str) -> None:
        body = self._read_json_body()
        days = str(body.get("days") or "397")
        reuse_key = bool(body.get("reuse_key", False))
        revoke_old = bool(body.get("revoke_old", False))
        args = ["cert", "renew", "--ca", ca_id, "--name", slug, "--days", days, "--full-chain", "--include-root"]
        if reuse_key:
            args.append("--reuse-key")
        if revoke_old:
            args.append("--revoke-old")
        rc, out, err = run_homeca_cli(self.workspace_dir, self.homeca_bin, args)
        if rc != 0:
            self._send_json(404, {"error": err.strip() or out.strip() or "Certificate renewal failed"})
            return
        updated = find_latest_cert_record(self.workspace_dir, ca_id, slug)
        artifacts = load_cert_artifacts(self.workspace_dir, self.homeca_bin, ca_id, slug)
        self._send_json(200, {"action": "renewed", "certificate": updated, "artifacts": artifacts})

    def _handle_api_cert_revoke(self, ca_id: str, slug: str) -> None:
        body = self._read_json_body()
        reason = str(body.get("reason") or "unspecified")
        rc, out, err = run_homeca_cli(
            self.workspace_dir,
            self.homeca_bin,
            ["cert", "revoke", "--ca", ca_id, "--name", slug, "--reason", reason],
        )
        if rc != 0:
            self._send_json(404, {"error": err.strip() or out.strip() or "Certificate revocation failed"})
            return
        matches = [c for c in get_cert_list(self.workspace_dir, ca_filter=ca_id) if c.get("slug") == slug]
        revoked_matches = [c for c in matches if c.get("status") == "Revoked"]
        updated = revoked_matches[-1] if revoked_matches else (matches[-1] if matches else None)
        self._send_json(200, updated or {"ca_id": ca_id, "slug": slug, "status": "Revoked"})

    # ------------------------------------------------------------------
    # Handlers: Artifact Downloads & Mobile Onboarding
    # ------------------------------------------------------------------
    def _handle_ca_download(self, ca_id: str, artifact: str) -> None:
        if ca_id == "root":
            path = os.path.join(self.workspace_dir, "root", "certs", "ca.crt.pem")
            fname = "homeca-root.crt.pem"
        else:
            if artifact == "chain":
                path = os.path.join(self.workspace_dir, "intermediates", ca_id, "certs", "chain.pem")
                fname = f"homeca-{ca_id}-chain.pem"
            else:
                path = os.path.join(self.workspace_dir, "intermediates", ca_id, "certs", "intermediate.crt.pem")
                fname = f"homeca-{ca_id}.crt.pem"
        data = read_binary_file(path)
        if data is None:
            self._send_json(404, {"error": f"CA artifact not found for {ca_id}"})
            return
        self._send_bytes(200, data, "application/x-pem-file", filename=fname)

    def _handle_cert_download(self, ca_id: str, slug: str, artifact: str) -> None:
        if artifact in ("key", "p12"):
            if not self._require_auth():
                return

        issued_dir = os.path.join(self.workspace_dir, "intermediates", ca_id, "issued", slug)
        if not os.path.isdir(issued_dir):
            self._send_json(404, {"error": f"Certificate '{slug}' under '{ca_id}' not found"})
            return

        # Ensure fullchain & p12 artifacts exist
        fc_path = os.path.join(issued_dir, "certs", f"{slug}.fullchain.pem")
        fcr_path = os.path.join(issued_dir, "certs", f"{slug}.fullchain-root.pem")
        p12_path = os.path.join(issued_dir, "certs", f"{slug}.p12")
        if artifact in ("fullchain", "fullchain-root", "p12") and (
            not os.path.isfile(fc_path) or not os.path.isfile(fcr_path) or (artifact == "p12" and not os.path.isfile(p12_path))
        ):
            run_homeca_cli(
                self.workspace_dir,
                self.homeca_bin,
                ["cert", "export-chain", "--ca", ca_id, "--name", slug, "--include-root", "--pkcs12", "--pkcs12-pass", ""],
            )

        if artifact == "cert":
            fpath = os.path.join(issued_dir, "certs", f"{slug}.crt.pem")
            ctype, fname = "application/x-pem-file", f"{slug}.crt.pem"
        elif artifact == "chain":
            fpath = os.path.join(self.workspace_dir, "intermediates", ca_id, "certs", "chain.pem")
            ctype, fname = "application/x-pem-file", f"{ca_id}-chain.pem"
        elif artifact == "fullchain":
            fpath = fc_path
            ctype, fname = "application/x-pem-file", f"{slug}.fullchain.pem"
        elif artifact == "fullchain-root":
            fpath = fcr_path
            ctype, fname = "application/x-pem-file", f"{slug}.fullchain-root.pem"
        elif artifact == "key":
            fpath = os.path.join(issued_dir, "private", f"{slug}.key.pem")
            ctype, fname = "application/x-pem-file", f"{slug}.key.pem"
        elif artifact == "p12":
            fpath = p12_path
            ctype, fname = "application/x-pkcs12", f"{slug}.p12"
        else:
            self._send_json(400, {"error": f"Unsupported artifact type: {artifact}"})
            return

        data = read_binary_file(fpath)
        if data is None:
            self._send_json(404, {"error": f"Artifact '{artifact}' not found for {slug}"})
            return
        self._send_bytes(200, data, ctype, filename=fname)

    def _handle_java_keystore_download(self, storepass: str = "changeit", fmt: str = "pkcs12") -> None:
        ext = "jks" if fmt.lower() == "jks" else "p12"
        with tempfile.TemporaryDirectory() as tmpdir:
            out_file = os.path.join(tmpdir, f"homeca-truststore.{ext}")
            rc, out, err = run_homeca_cli(
                self.workspace_dir,
                self.homeca_bin,
                ["trust", "java-keystore", "--out", out_file, "--format", fmt, "--storepass", storepass, "--force"],
            )
            if rc != 0 or not os.path.isfile(out_file):
                self._send_json(400, {"error": err.strip() or out.strip() or "Failed to generate Java truststore"})
                return
            data = read_binary_file(out_file) or b""
            self._send_bytes(200, data, "application/x-pkcs12", filename=f"homeca-truststore.{ext}")

    def _handle_ios_mobileconfig(self) -> None:
        try:
            plist_bytes = build_apple_mobileconfig(self.workspace_dir)
        except FileNotFoundError as exc:
            self._send_json(404, {"error": str(exc)})
            return
        self._send_bytes(
            200,
            plist_bytes,
            "application/x-apple-aspen-config",
            filename="homeca-trust.mobileconfig",
        )

    def _handle_android_cert(self, target: str) -> None:
        ca_id = target[:-4] if target.endswith(".crt") or target.endswith(".cer") else target
        if ca_id == "root":
            fpath = os.path.join(self.workspace_dir, "root", "certs", "ca.crt.pem")
            data = read_binary_file(fpath)
            if data is None:
                self._send_json(404, {"error": "Root CA certificate not found"})
                return
            self._send_bytes(200, data, "application/x-x509-ca-cert", filename="homeca-root.crt")
            return
        if ca_id == "bundle":
            cas = get_ca_list(self.workspace_dir)
            chunks: List[bytes] = []
            for ca in cas:
                if ca.get("status") != "Active":
                    continue
                rel = ca["cert_path"]
                b = read_binary_file(os.path.join(self.workspace_dir, rel))
                if b:
                    chunks.append(b)
            if not chunks:
                self._send_json(404, {"error": "No active CA certificates found"})
                return
            self._send_bytes(200, b"".join(chunks), "application/x-x509-ca-cert", filename="homeca-bundle.crt")
            return

        fpath = os.path.join(self.workspace_dir, "intermediates", ca_id, "certs", "intermediate.crt.pem")
        data = read_binary_file(fpath)
        if data is None:
            self._send_json(404, {"error": f"Intermediate CA '{ca_id}' certificate not found"})
            return
        self._send_bytes(200, data, "application/x-x509-ca-cert", filename=f"homeca-{ca_id}.crt")

    def _handle_enroll_qr_svg(self) -> None:
        host = self.headers.get("Host") or "127.0.0.1:8080"
        enroll_url = f"http://{host}/enroll"
        svg_str = generate_qr_svg(enroll_url)
        self._send_bytes(200, svg_str.encode("utf-8"), "image/svg+xml")

    # ------------------------------------------------------------------
    # Handlers: HTML Web Dashboard & Mobile Onboarding Page
    # ------------------------------------------------------------------
    def _handle_enroll_html(self) -> None:
        cas = get_ca_list(self.workspace_dir)
        active_ints = [c for c in cas if c["type"] == "intermediate" and c.get("status") == "Active"]
        int_links = "".join(
            f'<li><a class="btn" href="/enroll/android/{html.escape(c["id"])}.crt">'
            f'Download Android CA: {html.escape(c["id"])} ({html.escape(c.get("cn", ""))})</a></li>'
            for c in active_ints
        )
        page = f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8"/>
  <meta name="viewport" content="width=device-width, initial-scale=1"/>
  <title>HomeCA — Mobile &amp; Device Trust Onboarding</title>
  <style>
    body {{ font-family: system-ui, -apple-system, sans-serif; margin: 2rem auto; max-width: 820px; padding: 0 1rem; color: #1e293b; background: #f8fafc; }}
    .card {{ background: #fff; border: 1px solid #e2e8f0; border-radius: 8px; padding: 1.25rem; margin-bottom: 1.25rem; }}
    .btn {{ display: inline-block; background: #2563eb; color: #fff; padding: 0.6rem 1rem; border-radius: 6px; text-decoration: none; font-weight: 600; margin: 0.25rem 0; }}
    .btn-secondary {{ background: #0f766e; }}
    ul {{ padding-left: 1.2rem; }}
  </style>
</head>
<body>
  <h1>HomeCA Mobile &amp; Device Trust Onboarding</h1>
  <p><a href="/">&larr; Back to Certificate Dashboard</a></p>

  <div class="card">
    <h2>Apple iOS / iPadOS / macOS (One-Tap Configuration Profile)</h2>
    <p>Installs the HomeCA Root CA and all active Intermediate Signing CAs via a unified Apple Configuration Profile.</p>
    <p><a class="btn" href="/enroll/ios.mobileconfig">Install Apple Trust Profile (.mobileconfig)</a></p>
    <ol>
      <li>Tap the button above in Safari and allow downloading the configuration profile.</li>
      <li>Open <strong>Settings &rarr; Profile Downloaded</strong> and tap <strong>Install</strong>.</li>
      <li>Go to <strong>Settings &rarr; General &rarr; About &rarr; Certificate Trust Settings</strong> and enable full trust for the HomeCA Root CA.</li>
    </ol>
  </div>

  <div class="card">
    <h2>Android Devices (X.509 CA Certificate Installer)</h2>
    <p>Download and import the Root CA and active Intermediate CAs into the Android system credential store:</p>
    <ul>
      <li><a class="btn btn-secondary" href="/enroll/android/root.crt">Download Android Root CA (root.crt)</a></li>
      {int_links}
      <li><a class="btn btn-secondary" href="/enroll/android/bundle.crt">Download Combined CA Bundle (bundle.crt)</a></li>
    </ul>
    <ol>
      <li>Tap <strong>Download Android Root CA (root.crt)</strong> above, or open <strong>Settings &rarr; Security &rarr; Encryption &amp; credentials &rarr; Install a certificate &rarr; CA certificate</strong>.</li>
    </ol>
  </div>

  <div class="card">
    <h2>Scan QR Code on Mobile Device</h2>
    <p><img src="/enroll/qr.svg" alt="Mobile Onboarding QR Code" width="180" height="180"/></p>
  </div>
</body>
</html>"""
        self._send_bytes(200, page.encode("utf-8"), "text/html; charset=utf-8")

    def _handle_dashboard_html(self, query: Dict[str, List[str]]) -> None:
        cas = get_ca_list(self.workspace_dir)
        certs = get_cert_list(self.workspace_dir, expiring_within=30)
        initialized = any(c["type"] == "root" for c in cas)
        active_ints = [c for c in cas if c["type"] == "intermediate" and c.get("status") == "Active"]

        ca_rows: List[str] = []
        for c in cas:
            cid = html.escape(str(c.get("id", "")))
            ctype = html.escape(str(c.get("type", "")))
            ccn = html.escape(str(c.get("cn", "")))
            cst = html.escape(str(c.get("status", "")))
            cmode = html.escape(str(c.get("storage_mode", "local")))
            cexp = html.escape(str(c.get("not_after", "")))
            dl_cert = html.escape(c["downloads"]["cert"])
            dl_chain = html.escape(c["downloads"]["chain"])
            ca_rows.append(
                f"<tr><td><code>{cid}</code></td><td>{ctype}</td><td>{ccn}</td>"
                f"<td><span class='badge badge-{cst}'>{cst}</span></td><td>{cmode}</td><td>{cexp}</td>"
                f"<td><a href='{dl_cert}'>Cert PEM</a> | <a href='{dl_chain}'>Chain PEM</a></td></tr>"
            )

        cert_rows: List[str] = []
        for cert in certs:
            ca_id = html.escape(str(cert.get("ca_id", "")))
            slug = html.escape(str(cert.get("slug", "")))
            serial = html.escape(str(cert.get("serial", "")))
            cn = html.escape(str(cert.get("subject_cn", slug)))
            sans = html.escape(", ".join(cert.get("sans") or []))
            prof = html.escape(str(cert.get("profile", "server")))
            exp = html.escape(str(cert.get("not_after", "")))
            eff = html.escape(str(cert.get("effective_status", "Active")))
            days_rem = int(cert.get("days_remaining", 0))
            dls = cert["downloads"]
            cert_rows.append(
                f"<tr>"
                f"<td><code>{slug}</code></td><td><code>{ca_id}</code></td><td><code>{serial}</code></td>"
                f"<td>{cn}<br/><small>{sans}</small></td><td>{prof}</td>"
                f"<td><span class='badge badge-{eff}'>{eff}</span> ({days_rem}d)</td><td>{exp}</td>"
                f"<td>"
                f"<a href='{html.escape(dls['cert'])}'>Cert</a> | "
                f"<a href='{html.escape(dls['fullchain'])}'>FullChain</a> | "
                f"<a href='{html.escape(dls['fullchain_root'])}'>FullChain+Root</a> | "
                f"<a href='{html.escape(dls['p12'])}'>PKCS#12</a> | "
                f"<a href='{html.escape(dls['key'])}'>Key</a>"
                f"</td>"
                f"<td>"
                f"<form method='POST' action='/actions/cert-renew' style='display:inline'>"
                f"<input type='hidden' name='ca' value='{ca_id}'/><input type='hidden' name='name' value='{slug}'/>"
                f"<button type='submit'>Renew</button></form> "
                f"<form method='POST' action='/actions/cert-revoke' style='display:inline'>"
                f"<input type='hidden' name='ca' value='{ca_id}'/><input type='hidden' name='name' value='{slug}'/>"
                f"<input type='hidden' name='reason' value='superseded'/>"
                f"<button type='submit'>Revoke</button></form>"
                f"</td></tr>"
            )

        int_options = "".join(
            f"<option value='{html.escape(c['id'])}'>{html.escape(c['id'])} ({html.escape(c.get('cn', ''))})</option>"
            for c in active_ints
        )

        init_section = ""
        if not initialized:
            init_section = """
            <div class="card">
              <h2>Initialize Root CA</h2>
              <form method="POST" action="/actions/root-init">
                <label>Common Name: <input type="text" name="cn" value="HomeCA Root Authority" required/></label>
                <label>Organization: <input type="text" name="org" value="HomeCA"/></label>
                <label>Country: <input type="text" name="country" value="US" maxlength="2"/></label>
                <button type="submit">Initialize Root CA</button>
              </form>
            </div>
            """

        page = f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8"/>
  <meta name="viewport" content="width=device-width, initial-scale=1"/>
  <title>HomeCA — Certificate Status &amp; Management</title>
  <style>
    body {{ font-family: system-ui, -apple-system, sans-serif; margin: 1.5rem auto; max-width: 1200px; padding: 0 1rem; color: #1e293b; background: #f8fafc; }}
    header {{ display: flex; justify-content: space-between; align-items: center; border-bottom: 2px solid #e2e8f0; padding-bottom: 1rem; margin-bottom: 1.5rem; }}
    .card {{ background: #fff; border: 1px solid #e2e8f0; border-radius: 8px; padding: 1.25rem; margin-bottom: 1.25rem; }}
    table {{ width: 100%; border-collapse: collapse; font-size: 0.92rem; }}
    th, td {{ border-bottom: 1px solid #e2e8f0; padding: 0.55rem; text-align: left; }}
    .badge {{ padding: 0.2rem 0.5rem; border-radius: 4px; font-weight: 600; font-size: 0.8rem; }}
    .badge-Active {{ background: #dcfce7; color: #166534; }}
    .badge-ExpiringSoon {{ background: #fef9c3; color: #854d0e; }}
    .badge-Expired, .badge-Revoked {{ background: #fee2e2; color: #991b1b; }}
    .badge-PendingCSR {{ background: #e0f2fe; color: #075985; }}
    .btn {{ background: #2563eb; color: #fff; padding: 0.5rem 0.9rem; border-radius: 6px; text-decoration: none; font-weight: 600; display: inline-block; }}
    form label {{ margin-right: 0.75rem; display: inline-block; margin-bottom: 0.5rem; }}
  </style>
</head>
<body>
  <header>
    <div>
      <h1 style="margin:0">HomeCA Certificate Authority Dashboard</h1>
      <small>Workspace: <code>{html.escape(self.workspace_dir)}</code></small>
    </div>
    <div>
      <a class="btn" href="/enroll">Mobile Onboarding (iOS &amp; Android)</a>
      <a class="btn" href="/api/v1/trust/java-keystore" style="background:#0f766e">Download Java Truststore (.p12)</a>
    </div>
  </header>

  {init_section}

  <div class="card">
    <h2>Certificate Authorities (Root &amp; Intermediate CAs)</h2>
    <table>
      <thead>
        <tr><th>CA ID</th><th>Type</th><th>Common Name</th><th>Status</th><th>Storage Mode</th><th>Expires</th><th>Downloads</th></tr>
      </thead>
      <tbody>
        {"".join(ca_rows) if ca_rows else "<tr><td colspan='7'>No CAs initialized yet.</td></tr>"}
      </tbody>
    </table>
  </div>

  <div class="card">
    <h2>Issued Leaf Certificates &amp; Expiration Status</h2>
    <table>
      <thead>
        <tr><th>Name</th><th>Issuing CA</th><th>Serial</th><th>Subject / SANs</th><th>Profile</th><th>Status</th><th>Expires</th><th>Downloads</th><th>Actions</th></tr>
      </thead>
      <tbody>
        {"".join(cert_rows) if cert_rows else "<tr><td colspan='9'>No leaf certificates issued yet.</td></tr>"}
      </tbody>
    </table>
  </div>

  <div class="card">
    <h2>Request New Leaf Certificate</h2>
    <form method="POST" action="/actions/cert-create">
      <label>Issuing CA: <select name="ca" required>{int_options}</select></label>
      <label>Name/Slug: <input type="text" name="name" placeholder="service.home.arpa" required/></label>
      <label>Common Name: <input type="text" name="cn" placeholder="service.home.arpa" required/></label>
      <label>SANs: <input type="text" name="san" placeholder="DNS:service.home.arpa,IP:192.168.1.10" required/></label>
      <label>Profile:
        <select name="profile">
          <option value="server">server</option>
          <option value="client">client</option>
          <option value="both">both</option>
        </select>
      </label>
      <label>Days: <input type="number" name="days" value="397" min="1" max="3650"/></label>
      <button type="submit">Issue Leaf Certificate</button>
    </form>
  </div>

  <div class="card">
    <h2>Request New Intermediate CA</h2>
    <form method="POST" action="/actions/intermediate-create">
      <label>Intermediate Slug: <input type="text" name="name" placeholder="int-services" required/></label>
      <label>Common Name: <input type="text" name="cn" placeholder="HomeCA Services CA" required/></label>
      <label>Parent CA: <input type="text" name="parent" value="root"/></label>
      <label>Pathlen: <input type="number" name="pathlen" value="0" min="0" max="5"/></label>
      <label><input type="checkbox" name="offline_csr" value="1"/> Generate Offline CSR Only (PendingCSR)</label>
      <button type="submit">Create Intermediate CA</button>
    </form>
  </div>
</body>
</html>"""
        self._send_bytes(200, page.encode("utf-8"), "text/html; charset=utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description="HomeCA Web Application & REST API Server")
    parser.add_argument("--dir", default=os.environ.get("HOMECA_DIR", "./ca-workspace"), help="HomeCA workspace directory")
    parser.add_argument("--host", default=os.environ.get("HOMECA_BIND_HOST", "127.0.0.1"), help="Bind IP address")
    parser.add_argument("--port", default=os.environ.get("HOMECA_BIND_PORT", "8080"), help="Bind TCP port")
    parser.add_argument("--api-token", default=os.environ.get("HOMECA_API_TOKEN", ""), help="Optional API / Bearer token")
    parser.add_argument("--homeca-bin", default=os.path.join(REPO_ROOT, "bin", "homeca"), help="Path to bin/homeca")

    try:
        args, unknown = parser.parse_known_args()
        if unknown:
            sys.stderr.write(f"[ERROR] Unknown arguments for serve: {' '.join(unknown)}\n")
            return 2
        port = int(args.port)
        if port < 1 or port > 65535:
            raise ValueError("Port out of range")
    except ValueError:
        sys.stderr.write(f"[ERROR] Invalid --port '{args.port}': must be an integer between 1 and 65535\n")
        return 2

    workspace_dir = os.path.abspath(args.dir)
    os.makedirs(workspace_dir, exist_ok=True)
    api_token = args.api_token.strip() or None

    if args.host == "0.0.0.0" and not api_token:
        sys.stderr.write(
            "[WARN] Starting HomeCA server on 0.0.0.0 without HOMECA_API_TOKEN / --api-token; "
            "mutating endpoints are unauthenticated.\n"
        )

    append_audit_event(
        workspace_dir,
        action="web.serve.start",
        ca_id="system",
        outcome="success",
        details=f"host={args.host} port={port} auth={'token' if api_token else 'none'}",
    )

    httpd = ThreadingHTTPServer((args.host, port), HomeCaRequestHandler)
    httpd.workspace_dir = workspace_dir  # type: ignore[attr-defined]
    httpd.homeca_bin = os.path.abspath(args.homeca_bin)  # type: ignore[attr-defined]
    httpd.api_token = api_token  # type: ignore[attr-defined]

    def handle_sigterm(signum: int, frame: Any) -> None:
        sys.exit(0)

    signal.signal(signal.SIGTERM, handle_sigterm)
    sys.stderr.write(f"[INFO] HomeCA Web UI & API listening on http://{args.host}:{port} (workspace: {workspace_dir})\n")
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        httpd.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
