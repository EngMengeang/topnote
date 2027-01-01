"""Small HTTPS JSON helper (standard library only)."""
import json
from pathlib import Path


def _context():
    import ssl  # here, because Windows needs a while for it and most people never use it
    ctx = ssl.create_default_context()
    # python.org installs on macOS often ship without certificates; use the system's.
    if not ctx.cert_store_stats()["x509_ca"] and Path("/etc/ssl/cert.pem").exists():
        ctx.load_verify_locations("/etc/ssl/cert.pem")
    return ctx


class NetError(Exception):
    """Never carries the URL or keys."""

    def __init__(self, message, status=0):
        super().__init__(message)
        self.status = status


def post(url, data, headers, timeout):
    import urllib.error
    import urllib.request
    req = urllib.request.Request(url, data=data, headers=headers, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=timeout, context=_context()) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        detail = e.read().decode("utf-8", "replace")
        try:  # the words in it, not the whole technical answer
            said = json.loads(detail)
            detail = str((said[0] if isinstance(said, list) else said)["error"]["message"])
        except (ValueError, KeyError, IndexError, TypeError):
            pass
        detail = detail[:200].rstrip(" .")
        raise NetError(f"HTTP {e.code}: {detail}", e.code) from None
    except (urllib.error.URLError, TimeoutError, OSError, ValueError) as e:
        raise NetError(f"Connection problem ({type(e).__name__})") from None


def post_json(url, payload, headers=None, timeout=60):
    return post(url, json.dumps(payload).encode("utf-8"),
                {"Content-Type": "application/json", **(headers or {})}, timeout)
