#!/usr/bin/env python3
"""Minimal read-only local HTTP quota adapter for T3 Code (Usage -> Limits).

Runs under a separate, credential-free unprivileged user (`copilot-council-quota`)
with loopback-only network access (127.0.0.1:8791). Reads only the sanitized
numeric snapshot written by `copilot-council-quota-fetch.service` and serves
T3 Code's version 1 HTTP quota JSON schema at `GET /quota`.
"""

from __future__ import annotations

import json
import math
import os
import signal
import sys
import time
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

BIND_HOST = "127.0.0.1"
BIND_PORT = int(os.environ.get("COPILOT_QUOTA_PORT", "8791"))
CACHE_PATH = Path(os.environ["COPILOT_QUOTA_CACHE_PATH"])
PROVIDER_INSTANCE_ID = os.environ.get("COPILOT_QUOTA_PROVIDER_ID", "copilot_shs")

# 5-minute refresh cadence: mark stale after 10 min (or refresh error),
# and unavailable (HTTP 503) after 60 min without a successful refresh.
STALE_AFTER_SECS = int(os.environ.get("COPILOT_QUOTA_STALE_SECS", "600"))
EXPIRE_AFTER_SECS = int(os.environ.get("COPILOT_QUOTA_EXPIRE_SECS", "3600"))

ALLOWED_HOSTS = {
    f"{BIND_HOST}:{BIND_PORT}",
    f"localhost:{BIND_PORT}",
}


def fmt_number(value: float) -> str:
    if abs(value - round(value)) < 1e-6:
        return f"{int(round(value)):,}"
    return f"{value:,.2f}".rstrip("0").rstrip(".")


def build_response() -> tuple[int, dict[str, Any], str]:
    """Return (http_status, payload_dict, quota_status_header)."""
    try:
        raw = json.loads(CACHE_PATH.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return (
            HTTPStatus.SERVICE_UNAVAILABLE,
            {"error": "quota_unavailable", "reason": "no_snapshot_yet"},
            "unavailable",
        )
    except Exception:
        return (
            HTTPStatus.SERVICE_UNAVAILABLE,
            {"error": "quota_unavailable", "reason": "invalid_snapshot"},
            "unavailable",
        )

    if not isinstance(raw, dict):
        return (
            HTTPStatus.SERVICE_UNAVAILABLE,
            {"error": "quota_unavailable", "reason": "invalid_snapshot"},
            "unavailable",
        )

    quota = raw.get("quota")
    fetched_epoch = raw.get("fetchedAtEpoch")
    if not isinstance(quota, dict) or not isinstance(fetched_epoch, (int, float)):
        return (
            HTTPStatus.SERVICE_UNAVAILABLE,
            {"error": "quota_unavailable", "reason": raw.get("lastError") or "unavailable"},
            "unavailable",
        )

    age_secs = max(0.0, time.time() - float(fetched_epoch))
    if age_secs > EXPIRE_AFTER_SECS:
        return (
            HTTPStatus.SERVICE_UNAVAILABLE,
            {"error": "quota_expired", "ageSeconds": int(age_secs)},
            "expired",
        )

    entitlement = quota.get("entitlementRequests")
    used = quota.get("usedRequests")
    overage = quota.get("overage", 0.0)
    is_unlimited = bool(quota.get("isUnlimitedEntitlement", False))
    token_based = bool(quota.get("tokenBasedBilling", False))

    if (
        is_unlimited
        or not isinstance(entitlement, (int, float))
        or not isinstance(used, (int, float))
        or not math.isfinite(entitlement)
        or not math.isfinite(used)
        or entitlement <= 0
        or used < 0
    ):
        return (
            HTTPStatus.SERVICE_UNAVAILABLE,
            {"error": "quota_unavailable", "reason": "no_finite_budget"},
            "unavailable",
        )

    used_percent = round(min(100.0, max(0.0, (float(used) / float(entitlement)) * 100.0)), 1)

    is_stale = age_secs > STALE_AFTER_SECS or bool(raw.get("lastError"))
    unit_suffix = " AIC" if token_based else ""
    window_label = f"{fmt_number(float(used))} / {fmt_number(float(entitlement))}{unit_suffix}"
    if isinstance(overage, (int, float)) and math.isfinite(overage) and overage > 0:
        window_label += f" (+{fmt_number(float(overage))} overage)"
    if is_stale:
        age_mins = max(1, int(round(age_secs / 60.0)))
        window_label += f" · stale ({age_mins}m)"

    # T3 Code version 1 HTTP quota schema (omits resetsAt because Copilot's
    # resetDate reflects query time rather than verified monthly renewal).
    payload: dict[str, Any] = {
        "version": 1,
        "accounts": [
            {
                "id": "copilot-shs",
                "label": "Copilot · SHS",
                "providerInstanceId": PROVIDER_INSTANCE_ID,
                "windows": [
                    {
                        "id": "monthly-ai-credits",
                        "kind": "monthly",
                        "label": window_label,
                        "usedPercent": used_percent,
                    }
                ],
            }
        ],
    }
    return HTTPStatus.OK, payload, ("stale" if is_stale else "fresh")


class QuotaHandler(BaseHTTPRequestHandler):
    server_version = "copilot-council-quota"
    sys_version = ""

    def log_message(self, _format: str, *_args: Any) -> None:
        # Quiet by default; never log headers or request details.
        return

    def _send_json(self, status: int, body: dict[str, Any], quota_status: str | None = None) -> None:
        raw = (json.dumps(body, separators=(",", ":")) + "\n").encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        if quota_status:
            self.send_header("X-Quota-Status", quota_status)
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self) -> None:
        host = (self.headers.get("Host") or "").strip().lower()
        if host not in ALLOWED_HOSTS:
            self._send_json(HTTPStatus.FORBIDDEN, {"error": "forbidden_host"})
            return
        # Reject browser cross-origin requests (T3 server requests have no Origin).
        if self.headers.get("Origin"):
            self._send_json(HTTPStatus.FORBIDDEN, {"error": "cross_origin_denied"})
            return
        if self.path != "/quota":
            self._send_json(HTTPStatus.NOT_FOUND, {"error": "not_found"})
            return

        status, payload, quota_status = build_response()
        self._send_json(status, payload, quota_status=quota_status)


def main() -> int:
    server = ThreadingHTTPServer((BIND_HOST, BIND_PORT), QuotaHandler)
    server.daemon_threads = True

    def handle_stop(_signum: int, _frame: Any) -> None:
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, handle_stop)
    signal.signal(signal.SIGINT, handle_stop)

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
