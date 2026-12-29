"""Minimal App Store Connect API client (no dependencies; signs ES256 JWTs with openssl).

Env: ASC_KEY_ID, ASC_KEY_PATH (default ~/.appstoreconnect/private_keys/AuthKey_<id>.p8),
     ASC_ISSUER_ID (team keys; omit for individual keys).

CLI: python3 asc.py GET /v1/apps
     python3 asc.py PATCH /v1/... '{"data": ...}'
"""
from __future__ import annotations

import base64, json, os, ssl, subprocess, sys, time, urllib.error, urllib.request

API = "https://api.appstoreconnect.apple.com"
# python.org builds ship without CA certs; fall back to macOS's bundle.
_SSL = ssl.create_default_context(cafile="/etc/ssl/cert.pem") if os.path.exists("/etc/ssl/cert.pem") else None


def _load_config():
    """Fill missing ASC_* env vars from ~/.appstoreconnect/config.env (KEY=value lines)."""
    path = os.path.expanduser("~/.appstoreconnect/config.env")
    if not os.path.exists(path):
        return
    for line in open(path):
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            if v.strip() and not os.environ.get(k.strip()):
                os.environ[k.strip()] = v.strip()


_load_config()


def _b64(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def _der_to_raw(der: bytes) -> bytes:
    # ECDSA DER: 30 len 02 lenR R 02 lenS S  →  32-byte R || 32-byte S
    assert der[0] == 0x30
    i = 2 if der[1] < 0x80 else 3
    out = b""
    for _ in range(2):
        assert der[i] == 0x02
        n = der[i + 1]
        v = der[i + 2:i + 2 + n].lstrip(b"\x00")
        out += v.rjust(32, b"\x00")
        i += 2 + n
    return out


def token() -> str:
    key_id = os.environ["ASC_KEY_ID"]
    path = os.path.expanduser(os.environ.get("ASC_KEY_PATH", f"~/.appstoreconnect/private_keys/AuthKey_{key_id}.p8"))
    now = int(time.time())
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    payload = {"aud": "appstoreconnect-v1", "iat": now, "exp": now + 15 * 60}
    issuer = os.environ.get("ASC_ISSUER_ID")
    if issuer:
        payload["iss"] = issuer
    else:
        payload["sub"] = "user"  # individual API key
    signing_input = f"{_b64(json.dumps(header).encode())}.{_b64(json.dumps(payload).encode())}"
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", path], input=signing_input.encode(),
                         capture_output=True, check=True).stdout
    return f"{signing_input}.{_b64(_der_to_raw(der))}"


def call(method: str, path: str, body=None, raw: bytes | None = None, headers=None, url: str | None = None):
    req = urllib.request.Request(url or (API + path), method=method,
                                 data=raw if raw is not None else (json.dumps(body).encode() if body is not None else None))
    if url is None:
        req.add_header("Authorization", f"Bearer {token()}")
    if body is not None:
        req.add_header("Content-Type", "application/json")
    for k, v in (headers or {}).items():
        req.add_header(k, v)
    try:
        with urllib.request.urlopen(req, context=_SSL) as r:
            data = r.read()
            return r.status, (json.loads(data) if data else None)
    except urllib.error.HTTPError as e:
        data = e.read()
        try:
            return e.code, json.loads(data)
        except Exception:
            return e.code, data.decode(errors="replace")


if __name__ == "__main__":
    m, p = sys.argv[1], sys.argv[2]
    b = json.loads(sys.argv[3]) if len(sys.argv) > 3 else None
    status, res = call(m, p, b)
    print(status)
    print(json.dumps(res, indent=2, ensure_ascii=False)[:6000] if not isinstance(res, str) else res[:3000])
