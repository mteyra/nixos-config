#!/usr/bin/env python3
"""Read-only Copilot Council quota fetcher.

Runs periodically under the isolated `copilot-council` service identity with
access to the encrypted systemd credential. Queries Copilot CLI's official
`account.getQuota` SDK JSON-RPC method, extracts only sanitized numeric
`premium_interactions` quota fields, and atomically writes them to the shared
runtime cache file read by the unprivileged, credential-free HTTP adapter.
"""

from __future__ import annotations

import json
import math
import os
import signal
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

COPILOT_BIN = os.environ["COPILOT_QUOTA_BIN"]
COPILOT_HOST = os.environ.get("COPILOT_QUOTA_GH_HOST", "shs.ghe.com")
CRED_NAME = os.environ.get("COPILOT_QUOTA_CRED_NAME", "copilot_github_token")
CACHE_PATH = Path(os.environ["COPILOT_QUOTA_CACHE_PATH"])
RPC_TIMEOUT_SECS = 20


def now_utc() -> tuple[float, str]:
    ts = time.time()
    iso = datetime.fromtimestamp(ts, tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    return ts, iso


def read_credential() -> str:
    cred_dir = os.environ.get("CREDENTIALS_DIRECTORY", "")
    if not cred_dir:
        raise RuntimeError("CREDENTIALS_DIRECTORY is not set")
    cred_path = Path(cred_dir) / CRED_NAME
    if not cred_path.is_file():
        raise RuntimeError(f"Credential file missing: {CRED_NAME}")
    token = cred_path.read_text(encoding="utf-8").strip()
    if not token or "\n" in token or "\r" in token:
        raise RuntimeError("Credential is empty or malformed")
    return token


def sanitize_num(val: Any) -> float | None:
    if isinstance(val, bool) or not isinstance(val, (int, float)):
        return None
    f = float(val)
    return f if math.isfinite(f) else None


def query_account_quota(token: str) -> dict[str, Any]:
    with tempfile.TemporaryDirectory(prefix="copilot-quota-") as tmp:
        os.chmod(tmp, 0o700)
        home_dir = os.path.join(tmp, "home")
        copilot_home = os.path.join(tmp, "copilot-home")
        cache_home = os.path.join(tmp, "cache")
        log_dir = os.path.join(tmp, "logs")
        for d in (home_dir, copilot_home, cache_home, log_dir):
            os.makedirs(d, mode=0o700, exist_ok=True)

        env = {
            "PATH": "/var/empty",
            "HOME": home_dir,
            "TMPDIR": tmp,
            "LANG": "C.UTF-8",
            "NO_COLOR": "1",
            "COPILOT_HOME": copilot_home,
            "COPILOT_CACHE_HOME": cache_home,
            "COPILOT_GH_HOST": COPILOT_HOST,
            "COPILOT_GITHUB_TOKEN": token,
            "COPILOT_ALLOW_PROCESS_SPAWN": "false",
            "COPILOT_AUTO_UPDATE": "false",
            "COPILOT_DISABLE_LOGIN_SHELL_ENV": "true",
            "COPILOT_PLUGIN_DIR_ONLY": "true",
            "COPILOT_TELEMETRY_DISABLED": "true",
            "COPILOT_DISABLE_DESKTOP_NOTIFICATIONS": "1",
            "COPILOT_MCP_TOOL_CACHE": "false",
            "COPILOT_BASH_PATH": "/nonexistent",
            "USE_TGREP": "false",
        }

        proc = subprocess.Popen(
            [
                COPILOT_BIN,
                "--headless",
                "--stdio",
                "--no-auto-update",
                "--no-custom-instructions",
                "--no-experimental",
                "--disallow-temp-dir",
                "--disable-client-telemetry",
                "--secret-env-vars=COPILOT_GITHUB_TOKEN",
                "--log-dir",
                log_dir,
                "--log-level",
                "error",
            ],
            cwd=os.getcwd(),
            env=env,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        env.clear()
        assert proc.stdin is not None and proc.stdout is not None and proc.stderr is not None

        def _on_timeout(_sig: int, _frame: Any) -> None:
            raise TimeoutError("account.getQuota timed out")

        prev_handler = signal.signal(signal.SIGALRM, _on_timeout)
        signal.alarm(RPC_TIMEOUT_SECS)
        try:
            body = json.dumps(
                {"jsonrpc": "2.0", "id": 1, "method": "account.getQuota", "params": {}},
                separators=(",", ":"),
            ).encode("utf-8")
            frame = f"Content-Length: {len(body)}\r\n\r\n".encode("ascii") + body
            proc.stdin.write(frame)
            proc.stdin.flush()
            return read_lsp_response(proc.stdout)
        except TimeoutError:
            raise RuntimeError("account.getQuota timed out")
        finally:
            signal.alarm(0)
            signal.signal(signal.SIGALRM, prev_handler)
            try:
                proc.communicate(timeout=3)
            except Exception:
                proc.kill()
                try:
                    proc.wait(timeout=3)
                except Exception:
                    pass


def read_lsp_response(stream: Any) -> dict[str, Any]:
    while True:
        headers: dict[str, str] = {}
        while True:
            line = stream.readline()
            if not line:
                raise RuntimeError("No account.getQuota response received")
            text = line.decode("ascii", errors="replace").strip()
            if not text:
                break
            if ":" in text:
                k, v = text.split(":", 1)
                headers[k.strip().lower()] = v.strip()
        raw_len = headers.get("content-length")
        if raw_len is None:
            raise RuntimeError("Missing Content-Length header from Copilot CLI")
        content_length = int(raw_len)
        if content_length < 0 or content_length > 1024 * 1024:
            raise RuntimeError("Invalid Content-Length from Copilot CLI")
        payload = stream.read(content_length)
        if len(payload) != content_length:
            raise RuntimeError("Truncated JSON-RPC frame from Copilot CLI")
        msg = json.loads(payload.decode("utf-8"))
        if isinstance(msg, dict) and msg.get("id") == 1:
            if "error" in msg:
                raise RuntimeError("account.getQuota returned an RPC error")
            res = msg.get("result")
            if not isinstance(res, dict):
                raise RuntimeError("account.getQuota returned malformed result")
            return res


def extract_sanitized_quota(result: dict[str, Any]) -> dict[str, Any]:
    snapshots = result.get("quotaSnapshots")
    if not isinstance(snapshots, dict):
        raise RuntimeError("quotaSnapshots missing from account.getQuota")
    prem = snapshots.get("premium_interactions")
    if not isinstance(prem, dict):
        raise RuntimeError("premium_interactions missing from quotaSnapshots")

    entitlement = sanitize_num(prem.get("entitlementRequests"))
    used = sanitize_num(prem.get("usedRequests"))
    remaining_pct = sanitize_num(prem.get("remainingPercentage"))
    overage = sanitize_num(prem.get("overage")) or 0.0
    is_unlimited = bool(prem.get("isUnlimitedEntitlement", False))
    token_based = bool(prem.get("tokenBasedBilling", False))
    has_quota = bool(prem.get("hasQuota", not is_unlimited))

    if is_unlimited or entitlement is None or entitlement <= 0 or used is None or used < 0:
        raise RuntimeError("premium_interactions has no finite numeric budget")

    # Note: resetDate is deliberately omitted because it reflects query time
    # rather than a verified monthly renewal timestamp.
    return {
        "isUnlimitedEntitlement": False,
        "hasQuota": has_quota,
        "tokenBasedBilling": token_based,
        "entitlementRequests": entitlement,
        "usedRequests": used,
        "remainingPercentage": remaining_pct,
        "overage": max(0.0, overage),
    }


def write_cache_atomic(payload: dict[str, Any]) -> None:
    CACHE_PATH.parent.mkdir(mode=0o750, parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=".snapshot.", dir=str(CACHE_PATH.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(payload, fh, separators=(",", ":"))
            fh.write("\n")
        os.chmod(tmp_name, 0o640)
        os.replace(tmp_name, CACHE_PATH)
    except Exception:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def load_existing_cache() -> dict[str, Any] | None:
    try:
        data = json.loads(CACHE_PATH.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else None
    except Exception:
        return None


def main() -> int:
    ts, iso = now_utc()
    try:
        token = read_credential()
        result = query_account_quota(token)
        quota = extract_sanitized_quota(result)
        write_cache_atomic(
            {
                "version": 1,
                "fetchedAtEpoch": ts,
                "fetchedAt": iso,
                "lastAttemptEpoch": ts,
                "lastAttemptAt": iso,
                "lastError": None,
                "quota": quota,
            }
        )
        return 0
    except Exception as exc:
        err_msg = str(exc)
        # Never allow any credential value to appear in logs or cache.
        existing = load_existing_cache()
        if existing and isinstance(existing.get("quota"), dict) and existing.get("fetchedAtEpoch"):
            existing["lastAttemptEpoch"] = ts
            existing["lastAttemptAt"] = iso
            existing["lastError"] = "refresh_failed"
            try:
                write_cache_atomic(existing)
            except Exception:
                pass
        else:
            try:
                write_cache_atomic(
                    {
                        "version": 1,
                        "fetchedAtEpoch": None,
                        "fetchedAt": None,
                        "lastAttemptEpoch": ts,
                        "lastAttemptAt": iso,
                        "lastError": "unavailable",
                        "quota": None,
                    }
                )
            except Exception:
                pass
        print(f"copilot-council-quota-fetch: {err_msg}", file=sys.stderr, flush=True)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
