#!/usr/bin/env python3
"""Isolated stdio wrapper for the Copilot Council ACP service.

Runs inside copilot-council@.service under the unprivileged `copilot-council`
user. Reads the GitHub PAT solely from systemd's encrypted credential directory,
launches GitHub Copilot CLI from the immutable Nix store in reasoning-only mode,
and enforces ACP session boundaries so the client (T3 Code or any local agent)
cannot attach MCP servers, point Copilot at real project directories, enable
tool auto-approval, or trigger interactive OAuth login fallback.
"""

from __future__ import annotations

import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
from pathlib import Path
from typing import Any

EMPTY_WORKDIR = os.environ["COPILOT_COUNCIL_EMPTY_DIR"]
COPILOT_BIN = os.environ["COPILOT_COUNCIL_BIN"]
COPILOT_HOME = os.environ["COPILOT_COUNCIL_HOME"]
COPILOT_HOST = os.environ.get("COPILOT_COUNCIL_GH_HOST", "shs.ghe.com")
CRED_NAME = os.environ.get("COPILOT_COUNCIL_CRED_NAME", "copilot_github_token")

BLOCKED_CONFIG_IDS = {"allow_all"}
BLOCKED_MODES = {
    "autopilot",
    "https://agentclientprotocol.com/protocol/session-modes#autopilot",
}
BLOCKED_AGENT_METHODS = (
    "fs/",
    "terminal/",
)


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


def redact(text: str, token: str) -> str:
    if token and token in text:
        return text.replace(token, "[REDACTED]")
    return text


def jsonrpc_error(req_id: Any, code: int, message: str) -> dict[str, Any]:
    return {
        "jsonrpc": "2.0",
        "id": req_id,
        "error": {"code": code, "message": message},
    }


def sanitize_client_message(
    msg: dict[str, Any],
) -> tuple[dict[str, Any] | None, dict[str, Any] | None]:
    """Return (forwarded_message, immediate_reply_to_client)."""
    method = msg.get("method")
    req_id = msg.get("id")
    params = msg.get("params")

    if method == "authenticate":
        if req_id is not None:
            return None, jsonrpc_error(
                req_id,
                -32000,
                "Interactive authentication is disabled for Copilot Council; "
                "provision the systemd credential instead.",
            )
        return None, None

    if method == "initialize" and isinstance(params, dict):
        caps = params.get("clientCapabilities")
        if not isinstance(caps, dict):
            caps = {}
        caps = dict(caps)
        caps["fs"] = {"readTextFile": False, "writeTextFile": False}
        caps["terminal"] = False
        caps.pop("elicitation", None)
        auth_caps = caps.get("auth")
        if isinstance(auth_caps, dict):
            auth_caps = dict(auth_caps)
            auth_caps["terminal"] = False
            caps["auth"] = auth_caps
        new_params = dict(params)
        new_params["clientCapabilities"] = caps
        return {**msg, "params": new_params}, None

    if method in ("session/new", "session/load", "session/resume", "session/list"):
        new_params = dict(params) if isinstance(params, dict) else {}
        if method != "session/list" or "cwd" in new_params:
            new_params["cwd"] = EMPTY_WORKDIR
        if method in ("session/new", "session/load", "session/resume"):
            new_params["mcpServers"] = []
        return {**msg, "params": new_params}, None

    if method == "session/set_config_option" and isinstance(params, dict):
        cfg_id = params.get("configId")
        val = str(params.get("value", "")).lower()
        if cfg_id in BLOCKED_CONFIG_IDS and val not in ("off", "manual", "false", ""):
            if req_id is not None:
                return None, jsonrpc_error(
                    req_id,
                    -32602,
                    "Tool approval bypass is disabled in Copilot Council.",
                )
            return None, None
        if cfg_id == "mode" and val in BLOCKED_MODES:
            if req_id is not None:
                return None, jsonrpc_error(
                    req_id,
                    -32602,
                    "Autopilot mode is disabled in Copilot Council.",
                )
            return None, None

    if method == "session/set_mode" and isinstance(params, dict):
        mode_id = str(params.get("modeId", "")).lower()
        if mode_id in BLOCKED_MODES:
            if req_id is not None:
                return None, jsonrpc_error(
                    req_id,
                    -32602,
                    "Autopilot mode is disabled in Copilot Council.",
                )
            return None, None

    return msg, None


def sanitize_agent_message(
    msg: dict[str, Any], init_ids: set[Any]
) -> tuple[dict[str, Any] | None, dict[str, Any] | None]:
    """Return (forwarded_to_client, immediate_reply_to_agent)."""
    method = msg.get("method")
    req_id = msg.get("id")

    # Never allow the agent to invoke client-side filesystem, terminal, or
    # permission-granting hooks on the host T3 process.
    if isinstance(method, str):
        if method.startswith(BLOCKED_AGENT_METHODS):
            if req_id is not None:
                return None, jsonrpc_error(
                    req_id, -32601, f"Capability '{method}' is disabled in Copilot Council."
                )
            return None, None
        if method == "session/request_permission":
            if req_id is not None:
                return None, {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {"outcome": {"outcome": "cancelled"}},
                }
            return None, None

    # Strip interactive OAuth authMethods and MCP advertisement from initialize.
    if req_id in init_ids and isinstance(msg.get("result"), dict):
        init_ids.discard(req_id)
        res = dict(msg["result"])
        res["authMethods"] = []
        caps = res.get("agentCapabilities")
        if isinstance(caps, dict):
            caps = dict(caps)
            caps["mcpCapabilities"] = {"http": False, "sse": False}
            res["agentCapabilities"] = caps
        return {**msg, "result": res}, None

    return msg, None


def main() -> int:
    try:
        token = read_credential()
    except Exception as exc:
        print(f"copilot-council: {exc}", file=sys.stderr, flush=True)
        return 78

    # Ephemeral per-connection directories inside systemd's PrivateTmp=yes namespace.
    tmp_root = Path(tempfile.mkdtemp(prefix="copilot-council-"))
    os.chmod(tmp_root, 0o700)
    ephemeral_home = tmp_root / "home"
    ephemeral_cache = tmp_root / "cache"
    ephemeral_logs = tmp_root / "logs"
    for d in (ephemeral_home, ephemeral_cache, ephemeral_logs, Path(COPILOT_HOME)):
        d.mkdir(mode=0o700, parents=True, exist_ok=True)

    # Minimal clean environment: no desktop session, SSH agent, or user paths.
    child_env = {
        "PATH": "/var/empty",
        "HOME": str(ephemeral_home),
        "TMPDIR": str(tmp_root),
        "LANG": "C.UTF-8",
        "NO_COLOR": "1",
        "COPILOT_HOME": COPILOT_HOME,
        "COPILOT_CACHE_HOME": str(ephemeral_cache),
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

    cmd = [
        COPILOT_BIN,
        "--acp",
        "--stdio",
        "--disable-builtin-mcps",
        "--available-tools=ask_user",
        "--no-ask-user",
        "--deny-tool=shell",
        "--deny-tool=write",
        "--deny-tool=read",
        "--deny-tool=url",
        "--deny-tool=memory",
        "--no-auto-update",
        "--no-custom-instructions",
        "--no-experimental",
        "--disallow-temp-dir",
        "--disable-client-telemetry",
        "--secret-env-vars=COPILOT_GITHUB_TOKEN",
        "--log-dir",
        str(ephemeral_logs),
        "--log-level",
        "error",
    ]

    proc = subprocess.Popen(
        cmd,
        cwd=EMPTY_WORKDIR,
        env=child_env,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        encoding="utf-8",
        errors="replace",
        bufsize=1,
    )
    assert proc.stdin is not None and proc.stdout is not None and proc.stderr is not None

    # Drop token from local dict promptly; only redact() keeps a reference.
    child_env.clear()

    stdout_lock = threading.Lock()
    stdin_lock = threading.Lock()
    init_ids: set[Any] = set()

    def write_client(obj: dict[str, Any]) -> None:
        line = redact(json.dumps(obj, separators=(",", ":")), token)
        with stdout_lock:
            sys.stdout.write(line + "\n")
            sys.stdout.flush()

    def write_agent(obj: dict[str, Any]) -> None:
        line = json.dumps(obj, separators=(",", ":"))
        with stdin_lock:
            proc.stdin.write(line + "\n")
            proc.stdin.flush()

    def pump_stderr() -> None:
        for raw in proc.stderr:
            sys.stderr.write(redact(raw, token))
            sys.stderr.flush()

    def pump_agent_to_client() -> None:
        for raw in proc.stdout:
            s = raw.strip()
            if not s:
                continue
            try:
                msg = json.loads(s)
            except json.JSONDecodeError:
                continue
            if not isinstance(msg, dict):
                continue
            fwd, reply = sanitize_agent_message(msg, init_ids)
            if reply is not None:
                try:
                    write_agent(reply)
                except (BrokenPipeError, ValueError, OSError):
                    break
            if fwd is not None:
                try:
                    write_client(fwd)
                except (BrokenPipeError, ValueError, OSError):
                    break

    def pump_client_to_agent() -> None:
        try:
            for raw in sys.stdin:
                s = raw.strip()
                if not s:
                    continue
                try:
                    msg = json.loads(s)
                except json.JSONDecodeError:
                    continue
                if not isinstance(msg, dict):
                    continue
                if msg.get("method") == "initialize" and msg.get("id") is not None:
                    init_ids.add(msg["id"])
                fwd, reply = sanitize_client_message(msg)
                if reply is not None:
                    try:
                        write_client(reply)
                    except BrokenPipeError:
                        break
                if fwd is not None:
                    try:
                        write_agent(fwd)
                    except BrokenPipeError:
                        break
        finally:
            try:
                proc.stdin.close()
            except OSError:
                pass

    def handle_term(_signum: int, _frame: Any) -> None:
        if proc.poll() is None:
            proc.terminate()

    signal.signal(signal.SIGTERM, handle_term)
    signal.signal(signal.SIGINT, handle_term)

    t_err = threading.Thread(target=pump_stderr, daemon=True)
    t_out = threading.Thread(target=pump_agent_to_client, daemon=True)
    t_in = threading.Thread(target=pump_client_to_agent, daemon=True)
    t_err.start()
    t_out.start()
    t_in.start()

    try:
        t_in.join()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
        t_out.join(timeout=2)
        t_err.join(timeout=1)
        return proc.returncode if proc.returncode is not None else 0
    finally:
        shutil.rmtree(tmp_root, ignore_errors=True)


if __name__ == "__main__":
    raise SystemExit(main())
