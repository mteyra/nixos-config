"""The agentic secretary's laptop helper (design step 9, D63).

It connects *out* to the council every 20 seconds (every 10 minutes while the
council's hands are paused) and asks whether there is anything to do. Nothing
on the laptop listens on the network. Only commands from a fixed list exist,
each with its own handler below; anything else is refused and reported.

    laptop-hands           # keep asking (what the user service runs)
    laptop-hands --once    # ask once, do what came, exit

Token: read at run time from ~/.secrets/secretary-hands.token (chmod 600),
never in the Nix store or a repository. Council: $SECRETARY_HANDS_URL.
"""

import argparse
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

URL = os.environ.get("SECRETARY_HANDS_URL",
                     "https://secretary.mteyra.workers.dev/hands")
TOKEN_FILE = Path.home() / ".secrets" / "secretary-hands.token"
DEVICE = "laptop"
VERSION = "5"


def notify(command):
    """Show a desktop notification."""
    subprocess.run(["notify-send", "-a", "Secretary", command["title"],
                    command.get("body", "")], check=True, timeout=10)
    return "shown"


def web_link(url):
    """A plain web link: http or https, a host, no user:password@ in it."""
    parts = urllib.parse.urlsplit(url)
    web = parts.scheme in ("http", "https") and bool(parts.hostname)
    no_login = not parts.username and not parts.password
    return web and no_login and len(url) <= 2000


# xdg-open's exit codes (its man page, xdg-utils 1.2.1).
XDG_OPEN_FAILURES = {1: "bad command line", 2: "file not found",
                     3: "a required tool is missing", 4: "the action failed"}


def open_link(command):
    """Open a web link in the default browser (checked again here).

    On success xdg-open keeps running as long as the browser it started
    (its man page), so: an exit code other than 0 within 5 seconds is a
    failure, reported back; still running after that means the browser is up.
    """
    url = command["body"].strip()
    if not web_link(url):
        raise ValueError("not a plain web link")
    opener = subprocess.Popen(["xdg-open", url], stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL,
                              start_new_session=True)
    try:
        code = opener.wait(timeout=5)
    except subprocess.TimeoutExpired:
        return "opened (the browser started)"
    if code != 0:
        reason = XDG_OPEN_FAILURES.get(code, "unknown")
        raise subprocess.SubprocessError(f"xdg-open failed: exit {code}, {reason}")
    return "opened"


# The focus guard's last step (D114 in mteyra/agentic-secretary). The command
# names a laptop label ("youtube", or "movies|hdtoday"); only the *active*
# window is ever touched, and only if its class or title has that label in
# it. A browser loses only its current tab (Ctrl+W); any other app is asked to
# close its window, which it may still refuse (to save work). Hyprland's
# dispatchers (wiki.hypr.land, Dispatchers): `sendshortcut mod, key[, window]`
# and `closewindow window`, with the window given as `address:0x...` from
# `hyprctl -j activewindow`.
BROWSERS = ("firefox", "librewolf", "floorp", "zen", "chromium", "chrome",
            "brave", "vivaldi")


def hypr_instances():
    """Hyprland's instance signatures: from the environment, else the sockets
    in $XDG_RUNTIME_DIR/hypr (the same way tablet-mode finds them)."""
    found = []
    env_sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")
    if env_sig:
        found.append(env_sig)
    runtime = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
    for d in sorted((runtime / "hypr").glob("*")):
        if (d / ".socket.sock").exists() and d.name not in found:
            found.append(d.name)
    return found


def hyprctl(sig, *args):
    done = subprocess.run(["hyprctl", "--instance", sig, *args],
                          capture_output=True, text=True, timeout=5,
                          check=True)
    return done.stdout.strip()


def label_words(body):
    """"movies|hdtoday" -> the words to look for in the window's class and title."""
    words = []
    for part in body.lower().split("|"):
        part = part.strip()
        if part:
            words += [part, part.replace("-", " "), part.replace("-", "")]
    return [w for w in dict.fromkeys(words) if len(w) >= 3]


def close_window(command):
    """Close the active window, only if it is the label named."""
    words = label_words(command.get("body", ""))
    if not words:
        raise ValueError("no label to match")
    for sig in hypr_instances():
        try:
            window = json.loads(hyprctl(sig, "-j", "activewindow") or "{}")
        except (subprocess.SubprocessError, ValueError, OSError):
            continue
        address = window.get("address")
        if not address:
            return "nothing in front; left alone"
        cls = (window.get("class") or window.get("initialClass") or "").lower()
        seen = f"{cls} {window.get('title') or ''}".lower()
        if not any(w in seen for w in words):
            return f"not in front (the active window is {cls or 'unknown'}); left alone"
        if any(b in cls for b in BROWSERS):
            out = hyprctl(sig, "dispatch", "sendshortcut", f"CTRL,W,address:{address}")
            what = f"closed the tab ({cls})"
        else:
            out = hyprctl(sig, "dispatch", "closewindow", f"address:{address}")
            what = f"asked {cls or 'the window'} to close"
        if out and out != "ok":
            raise subprocess.SubprocessError(f"hyprctl: {out[:120]}")
        return what
    raise OSError("no Hyprland instance found")


# The menu (D77): the only things the council can make this laptop do. Never
# a terminal, a reboot or deleting anything; a new item is a new handler,
# added here by Marc. No lock: this laptop has no lock screen (D92). close is
# the focus guard's last step (D114).
HANDLERS = {"notify": notify, "open": open_link, "close": close_window}


def call(method, url, token, body=None):
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(
        url, data=data, method=method,
        headers={"Authorization": f"Bearer {token}",
                 "Content-Type": "application/json",
                 "User-Agent": f"laptop-hands/{VERSION}"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.loads(response.read() or b"{}")


def run_once(token):
    """Ask once, do what came, report back; returns seconds until the next ask."""
    query = urllib.parse.urlencode({"device": DEVICE, "version": VERSION})
    answer = call("GET", f"{URL}?{query}", token)
    for command in answer.get("commands", []):
        handler = HANDLERS.get(command.get("type"))
        if handler is None:
            ok, detail = False, "not a command this laptop knows"
        else:
            try:
                ok, detail = True, handler(command)
            except (OSError, subprocess.SubprocessError, KeyError,
                    ValueError) as error:
                ok, detail = False, str(error)
        call("POST", f"{URL}/ack", token,
             {"device": DEVICE, "id": command.get("id"), "ok": ok,
              "detail": detail})
        print(f"{command.get('type')} #{command.get('id')}: {detail}")
    return int(answer.get("poll_after_s", 20))


def main():
    parser = argparse.ArgumentParser(
        description="The agentic secretary's laptop helper.")
    parser.add_argument("--once", action="store_true",
                        help="ask once, do what came, exit")
    args = parser.parse_args()
    if not TOKEN_FILE.is_file():
        print(f"No token at {TOKEN_FILE}.", file=sys.stderr)
        return 1
    token = TOKEN_FILE.read_text().strip()
    while True:
        try:
            wait = run_once(token)
        except (urllib.error.URLError, OSError, ValueError) as error:
            print(f"council not reached: {error}", file=sys.stderr)
            wait = 60
        if args.once:
            return 0
        time.sleep(max(5, min(wait, 3600)))


if __name__ == "__main__":
    sys.exit(main())
