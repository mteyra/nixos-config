"""Send the saved Fitbit days to the agentic secretary (design step 3, D54).

    health-push              # days that changed since the last push (runs after health-sync)
    health-push --days 30    # look at the last 30 days instead of 7
    health-push --all        # send them again even if nothing changed
    health-push --print      # show what would be sent (datasets, point counts), send nothing

Each day is one POST to the council's event door:
{"source": "laptop", "type": "fitbit", "date": "YYYY-MM-DD", "<dataset>": [points], ...}
The council keeps it with its Health agent, never in Telegram or HQ; only the
dataset names and point counts reach its timeline. The raw files stay here.

Token: read at run time from ~/.secrets/secretary-events.token (chmod 600),
never in the Nix store or a repository. Without it, nothing is sent.
Door:  $SECRETARY_EVENTS_URL.  Data dir: $HEALTH_DATA_DIR, default ~/.local/share/health.
<data dir>/last-push.json remembers what was sent, so a day goes again only when it changed.
"""

import argparse
import datetime as dt
import hashlib
import json
import os
import sys
import urllib.error
import urllib.request
from pathlib import Path

DATA_DIR = Path(
    os.environ.get("HEALTH_DATA_DIR",
                   Path.home() / ".local" / "share" / "health")
)
URL = os.environ.get("SECRETARY_EVENTS_URL",
                     "https://secretary.mteyra.workers.dev/events")
TOKEN_FILE = Path(
    os.environ.get("HEALTH_TOKEN_FILE",
                   Path.home() / ".secrets" / "secretary-events.token")
)
STATE_FILE = DATA_DIR / "last-push.json"
MAX_BYTES = 2 * 1024 * 1024  # the door's limit for one Fitbit day


def datasets_of(day):
    """Everything saved for one day: {dataset: [points]}, empty ones left out."""
    datasets = {}
    for folder in sorted(p for p in DATA_DIR.iterdir() if p.is_dir()):
        path = folder / f"{day}.json"
        if not path.is_file():
            continue
        try:
            points = json.loads(path.read_text())
        except ValueError:
            continue
        if isinstance(points, list) and points:
            datasets[folder.name] = points
    return datasets


def post(body, token):
    """Send one day; raise OSError with the door's answer if it isn't ok."""
    request = urllib.request.Request(
        URL, data=body, method="POST",
        headers={"Authorization": f"Bearer {token}",
                 "Content-Type": "application/json",
                 "User-Agent": "health-push"})
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            answer = json.loads(response.read() or b"{}")
    except urllib.error.HTTPError as error:
        raise OSError(f"{error.code} {error.read()[:200]!r}") from None
    if not answer.get("ok"):
        raise OSError(f"the door answered {answer}")


def main():
    parser = argparse.ArgumentParser(
        description="Send the saved Fitbit days to the agentic secretary.")
    parser.add_argument("--days", type=int, default=7,
                        help="look at the last N days (default 7)")
    parser.add_argument("--all", action="store_true",
                        help="send every day again, changed or not")
    parser.add_argument("--print", action="store_true", dest="dry_run",
                        help="show what would be sent, send nothing")
    args = parser.parse_args()

    if not DATA_DIR.is_dir():
        print(f"No health data in {DATA_DIR} yet: nothing to send.")
        return 0
    token = None
    if not args.dry_run:
        if not TOKEN_FILE.is_file():
            print(f"No token at {TOKEN_FILE}: nothing sent.")
            return 0
        token = TOKEN_FILE.read_text().strip()
    try:
        state = json.loads(STATE_FILE.read_text())
    except (OSError, ValueError):
        state = {}

    today = dt.date.today()
    sent, failed = 0, []
    for back in range(max(args.days, 1) - 1, -1, -1):
        day = (today - dt.timedelta(days=back)).isoformat()
        datasets = datasets_of(day)
        if not datasets:
            continue
        payload = {"source": "laptop", "type": "fitbit", "date": day}
        payload.update(datasets)
        body = json.dumps(payload, separators=(",", ":")).encode()
        digest = hashlib.sha256(body).hexdigest()
        if args.dry_run:
            counts = ", ".join(f"{name} {len(points)}"
                               for name, points in datasets.items())
            print(f"{day}: {len(body) // 1024} KB · {counts}")
            continue
        if state.get(day) == digest and not args.all:
            continue
        if len(body) > MAX_BYTES:
            failed.append(f"{day}: {len(body)} bytes, over the door's limit")
            continue
        try:
            post(body, token)
        except OSError as error:
            failed.append(f"{day}: {error}")
            continue
        state[day] = digest
        sent += 1

    if args.dry_run:
        return 0
    oldest = (today - dt.timedelta(days=400)).isoformat()
    state = {day: digest for day, digest in state.items() if day >= oldest}
    STATE_FILE.write_text(json.dumps(state, indent=1, sort_keys=True) + "\n")
    print(f"Sent {sent} day(s) to the secretary.")
    for line in failed:
        print(f"  not sent: {line}", file=sys.stderr)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
