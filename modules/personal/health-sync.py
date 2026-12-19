"""Save Fitbit / Google Health data as local JSON files, one per type and day.

    health-sync                     # the last 7 days (what the timer runs)
    health-sync --days 30           # the last 30 days
    health-sync --since 2026-01-01  # everything since a date, fetched in chunks
    health-sync --days 1 --types sleep,daily-resting-heart-rate
                                    # only these types (the morning check)

Files: <data dir>/<type>/<YYYY-MM-DD>.json, each a JSON list of data points as
ghealth prints them (simplified JSON). Days that are re-fetched are overwritten,
so running it again never duplicates anything. A missing file means no data was
recorded that day (device not worn or not synced), not a zero.

<data dir>/last-sync.json says when the last run happened and what it found.

Data dir: $HEALTH_DATA_DIR, default ~/.local/share/health.
ghealth:  $GHEALTH, default `ghealth` on PATH.
"""

import argparse
import datetime as dt
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

GHEALTH = os.environ.get("GHEALTH", "ghealth")
DATA_DIR = Path(
    os.environ.get("HEALTH_DATA_DIR",
                   Path.home() / ".local" / "share" / "health")
)
# Days per request. The API allows 90 for most types, but only 14 for these
# rollups (ghealth refuses longer ranges with exit 3).
CHUNK_DAYS = 30
SHORT_CHUNK_DAYS = 14
SHORT_RANGE_TYPES = {"heart-rate", "total-calories", "active-minutes",
                     "calories-in-heart-rate-zone", "active-energy-burned",
                     "time-in-heart-rate-zone", "swim-lengths-data"}

# (data type, ghealth operation, extra flags)
SOURCES = [
    ("steps", "daily-rollup", []),
    ("distance", "daily-rollup", []),
    ("floors", "daily-rollup", []),
    ("total-calories", "daily-rollup", []),
    ("active-minutes", "daily-rollup", []),
    ("active-zone-minutes", "daily-rollup", []),
    ("heart-rate", "daily-rollup", []),
    ("daily-resting-heart-rate", "list", []),
    ("daily-heart-rate-variability", "list", []),
    ("daily-oxygen-saturation", "list", []),
    ("daily-respiratory-rate", "list", []),
    ("daily-vo2-max", "list", []),
    ("daily-sleep-temperature-derivations", "list", []),
    ("sleep", "list", ["--detail"]),
    ("exercise", "list", []),
    ("weight", "list", []),
    # Added 29 Nov for the secretary (D54): everything else the API offers
    # without extra permissions. Types the device doesn't record just show up
    # under "errors" in last-sync.json.
    ("active-energy-burned", "daily-rollup", []),
    ("time-in-heart-rate-zone", "daily-rollup", []),
    ("swim-lengths-data", "daily-rollup", []),
    ("heart-rate-variability", "list", []),
    ("oxygen-saturation", "list", []),
    ("respiratory-rate-sleep-summary", "list", []),
    ("activity-level", "list", []),
    ("sedentary-period", "list", []),
    ("vo2-max", "list", []),
    ("run-vo2-max", "list", []),
    ("body-fat", "list", []),
    ("core-body-temperature", "list", []),
    ("blood-glucose", "list", []),
    ("hydration-log", "list", []),
    ("nutrition-log", "list", []),
    ("height", "list", []),
]

# Within-the-day series, as Google's own rollups over a short window, fetched
# one day at a time: (saved as, data type, window). Per-minute heart rate is
# what shows a spike; 5-minute steps show when you walked.
INTRADAY = [
    ("heart-rate-minutes", "heart-rate", "60s"),
    ("steps-5min", "steps", "300s"),
]


class AuthError(Exception):
    pass


def run_ghealth(args):
    """Run ghealth and return its parsed JSON output."""
    proc = subprocess.run([GHEALTH, *args], capture_output=True, text=True,
                          timeout=180)
    if proc.returncode == 0:
        return json.loads(proc.stdout or "{}")
    try:
        message = json.loads(proc.stderr or proc.stdout)["error"]["message"]
    except (ValueError, KeyError, TypeError):
        message = (proc.stderr or proc.stdout).strip()[:300]
    # 2 = auth, 5 = not set up; an expired login also comes back as exit 4
    # "not authenticated" (seen 29 Nov), which should ask for a new login too.
    if proc.returncode in (2, 5) or "not authenticated" in message:
        raise AuthError(message)
    raise RuntimeError(f"exit {proc.returncode}: {message}")


def fetch(data_type, operation, flags, start, end):
    """All data points of one type between two dates (inclusive)."""
    base = ["data", data_type, operation,
            "--from", start.isoformat(), "--to", end.isoformat(), *flags]
    if operation != "list":
        return run_ghealth(base).get("dataPoints", [])
    points, token = [], None
    while True:
        paging = ["--page-token", token] if token else []
        page = run_ghealth(base + ["--limit", "500"] + paging)
        points += page.get("dataPoints", [])
        token = page.get("nextPageToken")
        if not token:
            return points


def points_of(response):
    """The data points of a ghealth answer, whatever the list is called."""
    if isinstance(response, list):
        return response
    for key in ("dataPoints", "rollupDataPoints", "points"):
        if isinstance(response.get(key), list):
            return response[key]
    return []


def fetch_intraday(data_type, window, day):
    """One day of a rollup over short windows (e.g. heart rate per minute)."""
    return points_of(run_ghealth(["data", data_type, "rollup",
                                  "--from", day.isoformat(),
                                  "--to", day.isoformat(),
                                  "--window-size", window]))


def save_day(name, day, points):
    """Write one day's points to <name>/<day>.json (nothing if empty)."""
    if not points:
        return 0
    folder = DATA_DIR / name
    folder.mkdir(parents=True, exist_ok=True)
    target = folder / f"{day.isoformat()}.json"
    temporary = target.with_suffix(".json.tmp")
    temporary.write_text(json.dumps(points, indent=1) + "\n")
    temporary.replace(target)
    return 1


def day_of(data_type, point):
    """The local day a data point belongs to (sleep counts for its wake day)."""
    keys = ["date", "end", "start", "time"] if data_type == "sleep" \
        else ["date", "start", "time", "end"]
    for key in keys:
        value = point.get(key)
        if isinstance(value, str) and len(value) >= 10:
            return value[:10]
    return None


def save(data_type, points):
    """Write points to one file per day; returns the number of days saved."""
    by_day = {}
    for point in points:
        day = day_of(data_type, point) or "undated"
        by_day.setdefault(day, []).append(point)
    folder = DATA_DIR / data_type
    folder.mkdir(parents=True, exist_ok=True)
    for day, day_points in by_day.items():
        target = folder / f"{day}.json"
        temporary = target.with_suffix(".json.tmp")
        temporary.write_text(json.dumps(day_points, indent=1) + "\n")
        temporary.replace(target)
    return len(by_day)


def chunks(start, end, size):
    while start <= end:
        stop = min(start + dt.timedelta(days=size - 1), end)
        yield start, stop
        start = stop + dt.timedelta(days=1)


def notify(title, body):
    if shutil.which("notify-send"):
        subprocess.run(["notify-send", "-a", "Health sync", title, body],
                       check=False)


def main():
    parser = argparse.ArgumentParser(
        description="Save Google Health (Fitbit) data as local JSON files.")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--days", type=int, default=7,
                       help="fetch the last N days (default 7)")
    group.add_argument("--since", type=dt.date.fromisoformat,
                       help="fetch everything since YYYY-MM-DD")
    parser.add_argument("--types",
                        help="only these types, comma-separated (default: all)")
    args = parser.parse_args()
    only = {t.strip() for t in args.types.split(",")} if args.types else None

    today = dt.date.today()
    start = args.since or today - dt.timedelta(days=max(args.days, 1) - 1)
    summary = {"ran_at": dt.datetime.now().astimezone().isoformat(),
               "from": start.isoformat(), "to": today.isoformat(),
               "days_saved": {}, "errors": {}}

    try:
        for data_type, operation, flags in SOURCES:
            if only is not None and data_type not in only:
                continue
            try:
                points = []
                size = SHORT_CHUNK_DAYS if data_type in SHORT_RANGE_TYPES \
                    else CHUNK_DAYS
                for chunk_start, chunk_end in chunks(start, today, size):
                    points += fetch(data_type, operation, flags,
                                    chunk_start, chunk_end)
                summary["days_saved"][data_type] = save(data_type, points)
            except (RuntimeError, ValueError,
                    subprocess.TimeoutExpired) as error:
                summary["errors"][data_type] = str(error)
        for name, data_type, window in INTRADAY:
            if only is not None and name not in only:
                continue
            try:
                days, day = 0, start
                while day <= today:
                    days += save_day(name, day,
                                     fetch_intraday(data_type, window, day))
                    day += dt.timedelta(days=1)
                summary["days_saved"][name] = days
            except (RuntimeError, ValueError,
                    subprocess.TimeoutExpired) as error:
                summary["errors"][name] = str(error)
    except AuthError as error:
        summary["errors"]["login"] = str(error)
        notify("Health sync needs a new login",
               "Run: ghealth auth login")
        print(f"Not logged in: {error}\nRun: ghealth auth login",
              file=sys.stderr)

    DATA_DIR.mkdir(parents=True, exist_ok=True)
    (DATA_DIR / "last-sync.json").write_text(
        json.dumps(summary, indent=1) + "\n")
    saved = sum(summary["days_saved"].values())
    print(f"Saved {saved} day files for {len(summary['days_saved'])} types "
          f"({start} to {today}) in {DATA_DIR}.")
    for data_type, error in summary["errors"].items():
        print(f"  {data_type}: {error}", file=sys.stderr)
    if "login" in summary["errors"]:
        return 2
    # Types the device doesn't record also show up as errors; only fail the
    # run when nothing at all could be fetched.
    return 0 if summary["days_saved"] else 1


if __name__ == "__main__":
    sys.exit(main())
