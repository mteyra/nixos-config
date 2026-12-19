#!/usr/bin/env python3
"""AI lid guard: let AI agents finish with the lid closed, then sleep normally.

How it works
------------
* Agent hooks (Antigravity, Claude Code, Codex) drop a small marker file while a
  prompt is being worked on and remove it when the agent stops.
* Other agent CLIs (gemini, aider, opencode, ollama, ...) are detected by CPU
  activity of their process tree.
* While anything is busy, the daemon holds a systemd-logind
  `handle-lid-switch` block inhibitor. Holding it while the lid is open changes
  nothing. If the lid gets closed meanwhile, logind does not sleep; the daemon
  switches the internal screen off and keeps watching.
* When the work is done (plus a short grace period), the daemon releases the
  inhibitor. logind re-checks the still-closed lid and runs the normal lid
  action from modules/shared/sleep.nix (suspend-then-hibernate on battery, suspend on
  AC). If logind does not do it within 20 s, the daemon asks for that same
  action itself.
* Safety caps release the hold early: battery floor, maximum closed-lid hold
  time, CPU over-temperature.

Subcommands
-----------
  ai-lid-guard daemon              run the guard (systemd user service)
  ai-lid-guard status              what would happen if you closed the lid now
  ai-lid-guard hold 45m            keep awake with lid closed for 45 min
                                   (for anything not detected, e.g. a browser)
  ai-lid-guard hold off            cancel a manual hold
  ai-lid-guard history             past guarded nights
  ai-lid-guard hook <src> <event>  called by agent hooks (reads JSON on stdin)
"""

import json
import os
import re
import signal
import subprocess
import sys
import time

# --------------------------------------------------------------------------
# Tunables (environment overrides are set by the NixOS module)
# --------------------------------------------------------------------------
def _env_num(name, default):
    try:
        return float(os.environ.get(name, default))
    except ValueError:
        return float(default)


GRACE_S = _env_num("AILG_GRACE_S", 90)              # idle time before release
HEUR_GRACE_S = _env_num("AILG_HEUR_GRACE_S", 300)    # CPU-heuristic linger
HEUR_CPU_PCT = _env_num("AILG_HEUR_CPU_PCT", 1.5)    # tree CPU % that counts as busy
MAX_HOLD_S = _env_num("AILG_MAX_HOLD_S", 4 * 3600)   # max time held with lid closed
BATTERY_FLOOR = _env_num("AILG_BATTERY_FLOOR", 20)   # % on battery -> sleep anyway
TEMP_LIMIT_C = _env_num("AILG_TEMP_LIMIT_C", 95)     # pkg temp limit ...
TEMP_LIMIT_S = _env_num("AILG_TEMP_LIMIT_S", 180)    # ... sustained this long
RUNNING_STALE_S = _env_num("AILG_RUNNING_STALE_S", 3 * 3600)
WAITING_STALE_S = _env_num("AILG_WAITING_STALE_S", 45 * 60)
INTERNAL_OUTPUT = os.environ.get("AILG_INTERNAL_OUTPUT", "eDP-1")

HEURISTIC_NAMES = set(
    os.environ.get(
        "AILG_HEURISTIC_NAMES",
        "codex gemini aider opencode goose crush cursor-agent amp qwen "
        "ollama llama-server llama-cli",
    ).split()
)
# Processes whose presence validates hook markers of a source (a crashed or
# closed app must not keep the laptop awake through a leftover marker).
SOURCE_PROCS = {
    "antigravity": {"language_server", "language_server_linux_x64"},
    "claude": {"claude"},
    "codex": {"codex"},
}

INTERPRETERS = {"node", "bun", "deno", "python3", "python", ".node-wrapped"}

POLL_S = 2.0
HEUR_SAMPLE_S = 15.0

RUNTIME = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
STATE_DIR = os.path.join(RUNTIME, "ai-lid-guard")
MARKER_DIR = os.path.join(STATE_DIR, "markers")
HOLD_FILE = os.path.join(STATE_DIR, "hold.json")
STATUS_FILE = os.path.join(STATE_DIR, "status.json")
HISTORY_DIR = os.path.join(
    os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"),
    "ai-lid-guard",
)
HISTORY_FILE = os.path.join(HISTORY_DIR, "history.log")
CLK_TCK = os.sysconf("SC_CLK_TCK")


def log(msg):
    print(msg, flush=True)


def read(path, default=""):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return default


def write_json_atomic(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = f"{path}.{os.getpid()}.tmp"
    with open(tmp, "w") as f:
        json.dump(data, f)
    os.replace(tmp, path)


def fmt_dur(seconds):
    seconds = int(max(0, seconds))
    h, rem = divmod(seconds, 3600)
    m, s = divmod(rem, 60)
    if h:
        return f"{h}h {m:02d}m"
    if m:
        return f"{m}m {s:02d}s"
    return f"{s}s"


# --------------------------------------------------------------------------
# Hook entry point (must be fast and must never break the agent)
# --------------------------------------------------------------------------
def cmd_hook(source, event):
    try:
        raw = sys.stdin.read() if not sys.stdin.isatty() else ""
        data = json.loads(raw) if raw.strip() else {}
    except Exception:
        data = {}
    try:
        sid = (
            data.get("conversationId")
            or data.get("session_id")
            or data.get("sessionId")
            or "unknown"
        )
        sid = re.sub(r"[^A-Za-z0-9_.-]", "_", str(sid))[:80]
        path = os.path.join(MARKER_DIR, f"{source}-{sid}.json")
        label = (data.get("lastUserInput") or data.get("prompt") or "").strip()
        label = " ".join(label.split())[:70]
        if event == "start":
            old = {}
            try:
                with open(path) as f:
                    old = json.load(f)
            except Exception:
                pass
            write_json_atomic(
                path,
                {
                    "source": source,
                    "id": sid,
                    "state": "running",
                    "since": old.get("since") if old.get("state") == "running" else time.time(),
                    "ts": time.time(),
                    "label": label or old.get("label", ""),
                },
            )
        elif event == "stop":
            # Antigravity tells us whether background work (tasks, timers) is
            # still pending; keep a "waiting" marker in that case.
            if data.get("fullyIdle") is False and data.get("terminationReason") not in (
                "USER_CANCELED",
                "ERROR",
            ):
                old = {}
                try:
                    with open(path) as f:
                        old = json.load(f)
                except Exception:
                    pass
                write_json_atomic(
                    path,
                    {
                        "source": source,
                        "id": sid,
                        "state": "waiting",
                        "since": old.get("since", time.time()),
                        "ts": time.time(),
                        "label": old.get("label", label),
                    },
                )
            else:
                # keep a short-lived "stopped" record so the daemon knows the
                # conversation's last file writes belong to a finished turn
                write_json_atomic(path, {"source": source, "id": sid, "state": "stopped",
                                         "ts": time.time()})
    except Exception as e:  # never fail the agent
        print(f"ai-lid-guard hook error: {e}", file=sys.stderr)
    # Antigravity parses stdout as JSON; Claude/Codex would inject stdout of
    # UserPromptSubmit into the model context, so they get nothing.
    if source == "antigravity":
        print("{}")
    return 0


# --------------------------------------------------------------------------
# System probes
# --------------------------------------------------------------------------
def lid_closed():
    for name in os.listdir("/proc/acpi/button/lid") if os.path.isdir("/proc/acpi/button/lid") else []:
        if "closed" in read(f"/proc/acpi/button/lid/{name}/state"):
            return True
    return False


def on_ac():
    base = "/sys/class/power_supply"
    for name in os.listdir(base):
        if read(f"{base}/{name}/type") == "Mains" and read(f"{base}/{name}/online") == "1":
            return True
    return False


def battery_pct():
    val = read("/sys/class/power_supply/BAT0/capacity")
    return int(val) if val.isdigit() else None


def pkg_temp_c():
    base = "/sys/class/thermal"
    for name in os.listdir(base):
        if name.startswith("thermal_zone") and read(f"{base}/{name}/type") == "x86_pkg_temp":
            v = read(f"{base}/{name}/temp")
            if v.lstrip("-").isdigit():
                return int(v) / 1000
    return None


def logind_prop(name):
    try:
        out = subprocess.run(
            ["busctl", "get-property", "org.freedesktop.login1", "/org/freedesktop/login1",
             "org.freedesktop.login1.Manager", name],
            capture_output=True, text=True, timeout=5,
        ).stdout.split(None, 1)
        return out[1].strip().strip('"') if len(out) == 2 else None
    except Exception:
        return None


def hypr_env():
    env = dict(os.environ)
    hdir = os.path.join(RUNTIME, "hypr")
    try:
        cands = [d for d in os.listdir(hdir) if os.path.exists(os.path.join(hdir, d, ".socket.sock"))]
        cands.sort(key=lambda d: os.path.getmtime(os.path.join(hdir, d)), reverse=True)
        if cands:
            env["HYPRLAND_INSTANCE_SIGNATURE"] = cands[0]
    except OSError:
        pass
    return env


def set_internal_screen(on):
    action = "enable" if on else "disable"
    try:
        subprocess.run(
            ["hyprctl", "dispatch", f'hl.dsp.dpms({{monitor="{INTERNAL_OUTPUT}", action="{action}"}})'],
            capture_output=True, timeout=5, env=hypr_env(),
        )
    except Exception as e:
        log(f"dpms {action} failed: {e}")


def notify(title, body, urgency="normal"):
    try:
        subprocess.run(
            ["notify-send", "-a", "AI lid guard", "-i", "system-suspend", "-u", urgency, title, body],
            capture_output=True, timeout=5,
        )
    except Exception:
        pass


def boot_minus_mono():
    return time.clock_gettime(time.CLOCK_BOOTTIME) - time.clock_gettime(time.CLOCK_MONOTONIC)


# --------------------------------------------------------------------------
# Process scan
# --------------------------------------------------------------------------
def scan_procs():
    procs = {}
    for pid in os.listdir("/proc"):
        if not pid.isdigit():
            continue
        try:
            with open(f"/proc/{pid}/stat") as f:
                stat = f.read()
            rp = stat.rindex(")")
            comm = stat[stat.index("(") + 1 : rp]
            fields = stat[rp + 2 :].split()
            ppid = int(fields[1])
            ticks = sum(int(x) for x in fields[11:15])  # utime stime cutime cstime
            try:
                with open(f"/proc/{pid}/cmdline", "rb") as f:
                    argv = f.read().split(b"\0")
            except OSError:
                argv = []
            names = {comm}
            if argv and argv[0]:
                names.add(os.path.basename(argv[0].decode(errors="ignore")))
            # script runtimes: `node /…/bin/gemini` counts as "gemini"
            if comm in INTERPRETERS and len(argv) > 1 and argv[1]:
                names.add(os.path.basename(argv[1].decode(errors="ignore")))
            procs[int(pid)] = (ppid, ticks, names)
        except (OSError, ValueError):
            continue
    return procs


def alive_sources(procs):
    alive = set()
    for _, (_, _, names) in procs.items():
        for src, pnames in SOURCE_PROCS.items():
            if names & pnames:
                alive.add(src)
    return alive


def heuristic_roots(procs):
    """pid -> (name, tree_ticks) for top-most processes matching HEURISTIC_NAMES."""
    children = {}
    for pid, (ppid, _, _) in procs.items():
        children.setdefault(ppid, []).append(pid)
    matched = {pid for pid, (_, _, names) in procs.items() if names & HEURISTIC_NAMES}
    roots = {}
    for pid in matched:
        p, top = procs[pid][0], True
        seen = 0
        while p > 1 and seen < 64:
            if p in matched:
                top = False
                break
            p = procs.get(p, (0,))[0]
            seen += 1
        if not top:
            continue
        total, stack = 0, [pid]
        while stack:
            q = stack.pop()
            total += procs.get(q, (0, 0))[1]
            stack.extend(children.get(q, []))
        name = sorted(procs[pid][2] & HEURISTIC_NAMES)[0]
        roots[pid] = (name, total)
    return roots


# --------------------------------------------------------------------------
# Signals
# --------------------------------------------------------------------------
def marker_signals(now, alive):
    sigs, ids = [], {}  # ids: conversation id -> ignore file writes up to this time
    try:
        names = os.listdir(MARKER_DIR)
    except FileNotFoundError:
        return sigs
    for name in names:
        if not name.endswith(".json"):
            continue
        path = os.path.join(MARKER_DIR, name)
        try:
            with open(path) as f:
                m = json.load(f)
        except Exception:
            continue
        age = now - float(m.get("ts", 0))
        src = m.get("source", "?")
        if m.get("state") == "stopped":
            if age > 600:
                try:
                    os.unlink(path)
                except OSError:
                    pass
            else:
                # hooked conversation: its next turn fires the start hook, so
                # its trailing file writes must not count as activity
                ids[str(m.get("id", ""))] = float("inf")
            continue
        stale = RUNNING_STALE_S if m.get("state") == "running" else WAITING_STALE_S
        if age > stale or (src in SOURCE_PROCS and src not in alive):
            try:
                os.unlink(path)
                log(f"dropped stale marker {name} (age {fmt_dur(age)}, app alive: {src in alive})")
            except OSError:
                pass
            continue
        desc = f"{src} {str(m.get('id', ''))[:8]} {m.get('state')} {fmt_dur(now - float(m.get('since', now)))}"
        if m.get("label"):
            desc += f': "{m["label"]}"'
        sigs.append(desc)
        ids[str(m.get("id", ""))] = float("inf")
    return sigs, ids


AGY_DIR = os.path.expanduser("~/.gemini/antigravity")
AGY_ACTIVITY_S = _env_num("AILG_AGY_ACTIVITY_S", 120)


def agy_activity_signals(now, skip_ids):
    """Antigravity conversations whose transcript/database was written recently.

    Covers conversations that started before the hooks existed and agents that
    are mid-stream. Long silent tool calls are covered by the hook markers.
    """
    recent = {}
    brain = os.path.join(AGY_DIR, "brain")
    try:
        for cid in os.listdir(brain):
            p = os.path.join(brain, cid, ".system_generated", "logs", "transcript.jsonl")
            try:
                age = now - os.stat(p).st_mtime
            except OSError:
                continue
            if age <= AGY_ACTIVITY_S and now - age > skip_ids.get(cid, 0):
                recent[cid] = min(age, recent.get(cid, age))
    except OSError:
        pass
    conv = os.path.join(AGY_DIR, "conversations")
    try:
        for name in os.listdir(conv):
            if not name.endswith(".db-wal"):
                continue
            cid = name[: -len(".db-wal")]
            try:
                age = now - os.stat(os.path.join(conv, name)).st_mtime
            except OSError:
                continue
            if age <= AGY_ACTIVITY_S and now - age > skip_ids.get(cid, 0):
                recent[cid] = min(age, recent.get(cid, age))
    except OSError:
        pass
    return [
        f"antigravity {cid[:8]} wrote {fmt_dur(age)} ago"
        for cid, age in sorted(recent.items(), key=lambda kv: kv[1])
    ]


def hold_signal(now):
    try:
        with open(HOLD_FILE) as f:
            h = json.load(f)
        if float(h["until"]) > now:
            return [f"manual hold, {fmt_dur(float(h['until']) - now)} left"]
        os.unlink(HOLD_FILE)
    except FileNotFoundError:
        pass
    except Exception:
        pass
    return []


# --------------------------------------------------------------------------
# Daemon
# --------------------------------------------------------------------------
class Guard:
    def __init__(self):
        self.inhibitor = None
        self.last_busy = 0.0
        self.last_signals = []
        self.heur_prev = {}        # pid -> (ticks, t)
        self.heur_active = {}      # pid -> (name, last_active_ts)
        self.heur_last_sample = 0.0
        self.agy_sigs = []
        self.agy_last_scan = 0.0
        self.prev_lid = lid_closed()
        self.lid_closed_at = time.time() if self.prev_lid else None
        self.screen_off_by_us = False
        self.latched = None        # reason string while a safety cap forced release
        self.hot_since = None
        self.session = None        # current guarded closed-lid session
        self.pending_fallback = None
        self.pending_summary = None

    # -- inhibitor -----------------------------------------------------------
    def hold(self):
        if self.inhibitor and self.inhibitor.poll() is None:
            return
        self.inhibitor = subprocess.Popen(
            ["systemd-inhibit", "--what=handle-lid-switch", "--who=AI lid guard",
             "--why=An AI agent is still working; sleeps when it finishes", "--mode=block",
             "sleep", "infinity"],
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        log("inhibitor taken (lid close will wait for AI work)")

    def release(self):
        if not self.inhibitor:
            return False
        if self.inhibitor.poll() is None:
            self.inhibitor.terminate()
            try:
                self.inhibitor.wait(5)
            except subprocess.TimeoutExpired:
                self.inhibitor.kill()
        self.inhibitor = None
        log("inhibitor released")
        return True

    @property
    def holding(self):
        return bool(self.inhibitor and self.inhibitor.poll() is None)

    # -- heuristics ----------------------------------------------------------
    def heuristic_signals(self, now, procs):
        if now - self.heur_last_sample >= HEUR_SAMPLE_S:
            roots = heuristic_roots(procs)
            for pid, (name, ticks) in roots.items():
                prev = self.heur_prev.get(pid)
                if prev:
                    dt = now - prev[1]
                    pct = 100.0 * (ticks - prev[0]) / CLK_TCK / dt if dt > 0 else 0
                    if pct >= HEUR_CPU_PCT:
                        self.heur_active[pid] = (name, now, pct)
                self.heur_prev[pid] = (ticks, now)
            for pid in list(self.heur_prev):
                if pid not in roots:
                    self.heur_prev.pop(pid, None)
                    self.heur_active.pop(pid, None)
            self.heur_last_sample = now
        sigs = []
        for pid, (name, ts, pct) in list(self.heur_active.items()):
            if now - ts <= HEUR_GRACE_S:
                sigs.append(f"{name} (pid {pid}) busy, {pct:.0f}% CPU {fmt_dur(now - ts)} ago")
            else:
                self.heur_active.pop(pid, None)
        return sigs

    # -- main loop -----------------------------------------------------------
    def tick(self):
        now = time.time()
        procs = scan_procs()
        alive = alive_sources(procs)
        msigs, mids = marker_signals(now, alive)
        if now - self.agy_last_scan >= HEUR_SAMPLE_S / 3:
            self.agy_sigs = agy_activity_signals(now, mids) if "antigravity" in alive else []
            self.agy_last_scan = now
        signals = msigs + self.agy_sigs + hold_signal(now) + self.heuristic_signals(now, procs)
        if signals:
            self.last_busy = now
            self.last_signals = signals

        closed = lid_closed()
        ac = on_ac()
        batt = battery_pct()
        temp = pkg_temp_c()

        # lid transitions
        if closed and not self.prev_lid:
            self.lid_closed_at = now
            if self.holding and logind_prop("Docked") != "true":
                set_internal_screen(False)
                self.screen_off_by_us = True
                self.session = {
                    "closed_at": now, "batt_start": batt, "ac": ac,
                    "signals": list(signals or self.last_signals),
                }
                log(f"lid closed while AI work active -> staying awake: {'; '.join(self.session['signals'])}")
        elif not closed and self.prev_lid:
            self.lid_closed_at = None
            self.latched = None
            self.hot_since = None
            self.pending_fallback = None
            if self.screen_off_by_us:
                set_internal_screen(True)
                self.screen_off_by_us = False
            if self.session:   # opened before the work finished
                self.finish_session(now, batt, "lid opened before work finished", slept=False)
            if self.pending_summary:
                s = self.pending_summary
                self.pending_summary = None
                notify("AI work finished, then the laptop slept",
                       f"Kept awake {fmt_dur(s['held'])} with the lid closed "
                       f"({s['closed']} -> {s['released']}), then slept. "
                       f"Battery {s['batt_start']}% -> {s['batt_end']}%. Reason: {s['reason']}.")
        self.prev_lid = closed

        # safety caps (only matter while lid is closed and we hold)
        if closed and self.holding and not self.latched:
            held = now - (self.session["closed_at"] if self.session else now)
            if temp is not None and temp >= TEMP_LIMIT_C:
                self.hot_since = self.hot_since or now
            else:
                self.hot_since = None
            if held >= MAX_HOLD_S:
                self.latched = f"max hold time {fmt_dur(MAX_HOLD_S)} reached"
            elif not ac and batt is not None and batt <= BATTERY_FLOOR:
                self.latched = f"battery at {batt}% (floor {BATTERY_FLOOR:.0f}%)"
            elif self.hot_since and now - self.hot_since >= TEMP_LIMIT_S:
                self.latched = f"CPU at {temp:.0f} C for {fmt_dur(now - self.hot_since)}"

        want = (now - self.last_busy) < GRACE_S and self.last_busy > 0 and not self.latched

        if want:
            self.hold()
        elif self.holding:
            reason = self.latched or "AI work finished"
            if closed:
                log(f"releasing with lid closed: {reason} -> normal lid sleep")
                if self.screen_off_by_us:
                    set_internal_screen(True)   # so the screen is on after resume
                    self.screen_off_by_us = False
                self.release()
                self.pending_fallback = (now, boot_minus_mono())
                self.finish_session(now, batt, reason, slept=True)
            else:
                self.release()

        # fallback: logind should re-check the closed lid by itself once the
        # inhibitor is gone. If no suspend happened within 20 s, do it ourselves.
        if self.pending_fallback and closed:
            t0, bm0 = self.pending_fallback
            if boot_minus_mono() - bm0 > 5:
                log("system slept (logind handled the closed lid)")
                self.pending_fallback = None
            elif now - t0 >= 20:
                self.pending_fallback = None
                if logind_prop("Docked") == "true":
                    log("fallback skipped: docked")
                else:
                    action = logind_prop("HandleLidSwitch" if not ac else "HandleLidSwitchExternalPower")
                    if action in ("suspend", "suspend-then-hibernate", "hibernate", "hybrid-sleep"):
                        log(f"logind did not act; running systemctl {action}")
                        subprocess.run(["systemctl", action], capture_output=True, timeout=30)
                    else:
                        log(f"fallback skipped: lid action is {action!r}")

        self.write_status(now, closed, ac, batt, temp, signals)

    def finish_session(self, now, batt, reason, slept):
        s = self.session
        if not s:
            return
        self.session = None
        held = now - s["closed_at"]
        rec = {
            "closed": time.strftime("%H:%M", time.localtime(s["closed_at"])),
            "released": time.strftime("%H:%M", time.localtime(now)),
            "held": held, "batt_start": s["batt_start"], "batt_end": batt,
            "reason": reason, "slept": slept,
        }
        line = (
            f"{time.strftime('%Y-%m-%d', time.localtime(s['closed_at']))} "
            f"lid closed {rec['closed']}, held {fmt_dur(held)} until {rec['released']} "
            f"({reason}; {'then slept' if slept else 'no sleep'}), battery "
            f"{s['batt_start']}% -> {batt}%{' on AC' if s['ac'] else ''}; work: {'; '.join(s['signals'])}"
        )
        log(line)
        try:
            os.makedirs(HISTORY_DIR, exist_ok=True)
            with open(HISTORY_FILE, "a") as f:
                f.write(line + "\n")
        except OSError:
            pass
        if slept:
            self.pending_summary = rec

    def write_status(self, now, closed, ac, batt, temp, signals):
        try:
            write_json_atomic(STATUS_FILE, {
                "ts": now, "holding": self.holding, "lid_closed": closed, "ac": ac,
                "battery": batt, "temp": temp, "signals": signals,
                "idle_for": (now - self.last_busy) if self.last_busy else None,
                "latched": self.latched, "grace": GRACE_S,
                "session": self.session,
            })
        except OSError:
            pass

    def shutdown(self, *_):
        if self.screen_off_by_us:
            set_internal_screen(True)
        self.release()
        sys.exit(0)


def cmd_daemon():
    os.makedirs(MARKER_DIR, exist_ok=True)
    g = Guard()
    signal.signal(signal.SIGTERM, g.shutdown)
    signal.signal(signal.SIGINT, g.shutdown)
    log(f"started: grace {GRACE_S:.0f}s, max hold {fmt_dur(MAX_HOLD_S)}, battery floor "
        f"{BATTERY_FLOOR:.0f}%, temp limit {TEMP_LIMIT_C:.0f} C, heuristics: {' '.join(sorted(HEURISTIC_NAMES))}")
    while True:
        try:
            g.tick()
        except Exception as e:
            log(f"tick error: {e!r}")
        time.sleep(POLL_S)


# --------------------------------------------------------------------------
# User commands
# --------------------------------------------------------------------------
def cmd_status():
    try:
        with open(STATUS_FILE) as f:
            s = json.load(f)
    except Exception:
        print("ai-lid-guard daemon is not running (systemctl --user status ai-lid-guard)")
        return 1
    age = time.time() - s["ts"]
    if age > 30:
        print(f"warning: daemon status is {fmt_dur(age)} old (daemon stuck or stopped?)")
    if s["holding"] and s["signals"]:
        print("ARMED: closing the lid now keeps the laptop awake until this finishes:")
        for sig in s["signals"]:
            print(f"  - {sig}")
    elif s["holding"]:
        left = max(0, s["grace"] - (s["idle_for"] or 0))
        print(f"ARMED (grace): work just finished; normal lid sleep returns in {fmt_dur(left)}")
    elif s.get("latched"):
        print(f"RELEASED by safety cap: {s['latched']}")
    else:
        print("Idle: closing the lid sleeps normally (no AI work detected).")
    print(f"lid {'closed' if s['lid_closed'] else 'open'}, "
          f"{'AC' if s['ac'] else 'battery'} {s['battery']}%, CPU {s['temp']} C")
    print(f"caps: battery floor {BATTERY_FLOOR:.0f}%, max closed-lid hold {fmt_dur(MAX_HOLD_S)}, "
          f"CPU {TEMP_LIMIT_C:.0f} C for {fmt_dur(TEMP_LIMIT_S)}")
    return 0


def parse_duration(text):
    m = re.fullmatch(r"(?:(\d+)h)?\s*(?:(\d+)m)?\s*(?:(\d+)s)?", text.strip())
    if not m or not any(m.groups()):
        if text.isdigit():
            return int(text) * 60
        raise ValueError(text)
    h, mi, s = (int(x or 0) for x in m.groups())
    return h * 3600 + mi * 60 + s


def cmd_hold(arg):
    if arg in ("off", "cancel", "stop", "0"):
        try:
            os.unlink(HOLD_FILE)
        except FileNotFoundError:
            pass
        print("manual hold cancelled")
        return 0
    try:
        secs = parse_duration(arg)
    except ValueError:
        print("usage: ai-lid-guard hold 45m | 1h30m | off")
        return 2
    secs = min(secs, MAX_HOLD_S)
    write_json_atomic(HOLD_FILE, {"until": time.time() + secs})
    print(f"holding for {fmt_dur(secs)}: close the lid whenever; it sleeps when the time is up "
          f"(or when detected AI work finishes, whichever is later)")
    return 0


def cmd_history():
    print(read(HISTORY_FILE, "no guarded lid closes yet"))
    return 0


def main(argv):
    if len(argv) >= 4 and argv[1] == "hook":
        return cmd_hook(argv[2], argv[3])
    if len(argv) >= 2 and argv[1] == "daemon":
        return cmd_daemon()
    if len(argv) >= 3 and argv[1] == "hold":
        return cmd_hold(argv[2])
    if len(argv) >= 2 and argv[1] == "history":
        return cmd_history()
    if len(argv) == 1 or argv[1] == "status":
        return cmd_status()
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
