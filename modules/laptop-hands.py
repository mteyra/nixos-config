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
VERSION = "1"


def notify(command):
    """Show a desktop notification."""
    subprocess.run(["notify-send", "-a", "Secretary", command["title"],
                    command.get("body", "")], check=True, timeout=10)
    return "shown"


# The only things the council can make this laptop do. Closing a window or
# locking the screen come later, each as its own handler.
HANDLERS = {"notify": notify}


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
            except (OSError, subprocess.SubprocessError, KeyError) as error:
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
