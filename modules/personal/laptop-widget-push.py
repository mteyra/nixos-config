"""laptop-widget-push: today's laptop screen time -> the iPhone widget (MP8).

Runs nixcare's `laptop-report --json` for today since local midnight and keeps:
  active_seconds, the top 10 labels (nixcare's fixed list: listed sites,
  Claude Code, <terminal>-shell, app names) with seconds, active seconds per
  hour of today, yesterday's active time up to the same clock time, the last
  7 days' totals, updated_at. Yesterday comes from what this script remembered
  of it (its hours and its total, in the state file), never from a report
  reaching back over a day and a half: on 1 Dec such a window took nixcare
  past its 20 s limit (503) every time from mid-afternoon, and every push
  failed with it.
No window titles, URLs or unlisted sites leave the laptop.

Pushes only when the active time (or the day) changed since the last
successful push, so an idle laptop writes nothing.

  laptop-widget-push --print   print the JSON, send nothing
  laptop-widget-push           PUT it to $LAPTOP_WIDGET_URL if it changed
  laptop-widget-push --force   PUT it even if nothing changed

Whole past days for the council's screen-time page (agentic-secretary D138):
  laptop-widget-push --history 2          yesterday and the day before (every night)
  laptop-widget-push --history 30         as far back as the tracker can (once)
  laptop-widget-push --history 3 --print  show them, send nothing
Each day is the report since its midnight minus the report since the next
midnight: its total, every label over 30 s (top 30) and its 24 hours. The
tracker only reports "the last N hours", and a window too big for its
ActivityWatch budget falls back to samples without labels; the first such
day stops the run. How far back that is depends on how busy the laptop
was: ActivityWatch answers at most 20,000 events per window. (Until
nixcare #3, a long window also ran past nixcare's 20 s limit and got a 503.)
The nightly run keeps every day from now on. Sent to $SECRETARY_EVENTS_URL as {"source": "laptop",
"type": "laptop.day", ...} with ~/.secrets/secretary-events.token.

The token is read at run time from ~/.secrets/laptop-widget.token, so it is
never part of the Nix store or the repository.
"""

import json
import os
import subprocess
import sys
import time
import urllib.request
from datetime import datetime, timedelta
from pathlib import Path

REPORT = os.environ.get("LAPTOP_REPORT", "laptop-report")
TOKEN_FILE = Path.home() / ".secrets" / "laptop-widget.token"
EVENTS_URL = os.environ.get("SECRETARY_EVENTS_URL", "https://secretary.mteyra.workers.dev/events")
# The systemd units set it too; the default makes a run by hand work as well
# ("LAPTOP_WIDGET_URL is not set" on 1 Dec). Not a secret: the token is.
WIDGET_URL = os.environ.get("LAPTOP_WIDGET_URL", "https://laptop-widget.mteyra.workers.dev/laptop")
EVENTS_TOKEN_FILE = Path(
    os.environ.get("EVENTS_TOKEN_FILE",
                   Path.home() / ".secrets" / "secretary-events.token")
)
HISTORY_LABELS = 30
STATE_FILE = Path.home() / ".local" / "state" / "laptop-widget" / "last-push.json"
TOP_LABELS = 10


def report(hours, timeout=60, tries=1):
    """The tracker's summary of the last `hours`. nixcare stops a database
    query after 20 s and answers 503 ("temporarily unavailable"), which a
    window of a day and a half can hit on a busy laptop: with tries > 1 such
    an answer is tried again 20 s later. Its own error is kept for the message."""
    for attempt in range(1, tries + 1):
        run = subprocess.run(
            [REPORT, "--json", "--hours", f"{hours:.4f}"],
            capture_output=True, text=True, timeout=timeout,
        )
        if run.returncode == 0:
            return json.loads(run.stdout)
        error = (run.stderr or run.stdout).strip().splitlines()[-1:] or [f"exit {run.returncode}"]
        if attempt < tries and "503" in error[0]:
            time.sleep(int(os.environ.get("LAPTOP_REPORT_RETRY_S", "20")))
            continue
        raise subprocess.SubprocessError(error[0])


# Window class -> the name you know the app by. Everything is then lowercase,
# with "-" instead of spaces ("Claude Code" -> "claude-code").
RENAMES = {
    "com.rtosta.zapzap": "whatsapp",
    "zapzap": "whatsapp",
    "chrome-web.whatsapp.com__-Default": "whatsapp",
    "whatsapp-web": "whatsapp",
    "vesktop": "discord",
    "MainKt": "blip",  # Blip (a Kotlin app) shows up by its main class
    "spring": "beyond-all-reason",  # the game runs on the Spring engine
    "code": "vscode",
    "Code": "vscode",
    "google-chrome": "chrome",
    "Google-chrome": "chrome",
    ".eduvpn-gui-wrapped": "eduvpn",
    "org.gnome.FileRoller": "file-roller",
    "com.gabm.satty": "satty",
}


def tidy(name):
    name = RENAMES.get(name, name).strip()
    if name.startswith("."):
        name = name[1:]
    if name.endswith("-wrapped"):
        name = name[: -len("-wrapped")]
    if name.count(".") >= 2 and " " not in name:  # reverse-DNS app id
        name = name.rsplit(".", 1)[1]
    return "-".join(name.lower().split())


def labels_of(rep):
    labels = rep.get("labels")
    if labels is None:  # nixcare without labels: fall back to app names
        labels = [{"label": a["app"], "seconds": a["seconds"]} for a in rep.get("apps") or []]
    sums = {}
    for x in labels:
        name = tidy(x["label"])
        sums[name] = sums.get(name, 0) + x["seconds"]
    top = sorted(sums.items(), key=lambda kv: kv[1], reverse=True)[:TOP_LABELS]
    return [{"label": name, "seconds": round(sec)} for name, sec in top if sec >= 30]


def all_labels(rep):
    """Every label of a report, tidied and summed (labels_of keeps the top 10)."""
    labels = rep.get("labels")
    if labels is None:
        labels = [{"label": a["app"], "seconds": a["seconds"]} for a in rep.get("apps") or []]
    sums = {}
    for x in labels:
        name = tidy(x["label"])
        sums[name] = sums.get(name, 0) + x["seconds"]
    return sums


def hourly_of(rep, today):
    hours = [0] * 24
    for h in rep.get("hourly") or []:
        start = datetime.fromtimestamp(h["start"]).astimezone()
        if start.date() == today:
            hours[start.hour] += round(h["seconds"])
    return [min(3600, s) for s in hours]


def summary():
    now = datetime.now().astimezone()
    midnight = now.replace(hour=0, minute=0, second=0, microsecond=0)
    hours = max((now - midnight).total_seconds() / 3600, 1 / 60)
    today = report(hours)
    return now, {
        "active_seconds": round(today.get("active_screen_seconds") or 0),
        "labels": labels_of(today),
        "hourly": hourly_of(today, now.date()),
        "updated_at": now.isoformat(timespec="seconds"),
    }, hours


def yesterday_until_now(now):
    """Yesterday's active seconds up to this clock time, from the hours its
    pushes remembered; None if none did (the first day of this version, or a
    day the laptop never pushed)."""
    hourly = load_state().get("hours", {}).get((now.date() - timedelta(days=1)).isoformat())
    if not isinstance(hourly, list) or len(hourly) != 24:
        return None
    part = (now.minute * 60 + now.second) / 3600
    return round(sum(hourly[:now.hour]) + hourly[now.hour] * part)


def load_state():
    try:
        return json.loads(STATE_FILE.read_text())
    except (OSError, ValueError):
        return {}


def changed(now, payload):
    last = load_state()
    return last.get("day") != now.date().isoformat() or last.get("active_seconds") != payload["active_seconds"]


def daily_totals(now, payload):
    """Each day's total, remembered here (the daemon can't sum a whole week in
    one go). Today comes from the report; earlier days are what the last push
    of that day saw. Keeps two weeks."""
    days = load_state().get("days", {})
    days[now.date().isoformat()] = payload["active_seconds"]
    return dict(sorted(days.items())[-14:])


def week_of(now, days):
    keys = [(now.date() - timedelta(days=n)).isoformat() for n in range(6, -1, -1)]
    return [{"day": k, "seconds": days.get(k)} for k in keys]


def remember(now, payload, days):
    """Also today's seconds per hour, kept one more day: tomorrow they give
    "yesterday up to the same clock time"."""
    today = now.date().isoformat()
    keep = (now.date() - timedelta(days=1)).isoformat()
    hours = {d: h for d, h in load_state().get("hours", {}).items() if d == keep}
    hours[today] = payload["hourly"]
    STATE_FILE.parent.mkdir(parents=True, exist_ok=True)
    STATE_FILE.write_text(json.dumps({
        "day": today,
        "active_seconds": payload["active_seconds"],
        "days": days,
        "hours": hours,
    }))


def push(payload):
    token = TOKEN_FILE.read_text().strip()
    req = urllib.request.Request(
        WIDGET_URL,
        data=json.dumps(payload).encode(),
        method="PUT",
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
            "User-Agent": "laptop-widget-push",
        },
    )
    with urllib.request.urlopen(req, timeout=10) as resp:
        print(f"pushed: HTTP {resp.status}, active {payload['active_seconds']} s")


def local_midnight(day):
    """The local midnight starting `day`, with that day's own UTC offset."""
    return datetime(day.year, day.month, day.day).astimezone()


def history(days):
    """Yesterday and the `days - 1` before it, oldest first, as far back as
    the tracker can still report them with ActivityWatch."""
    now = datetime.now().astimezone()
    today = now.date()
    reports = {}

    def since(day):
        if day not in reports:
            hours = max((now - local_midnight(day)).total_seconds() / 3600, 1 / 60)
            rep = report(hours, timeout=120, tries=3)
            reports[day] = rep if rep.get("activity_source") == "activitywatch" else None
        return reports[day]

    out = []
    for back in range(1, days + 1):
        day = today - timedelta(days=back)
        try:
            start, end = since(day), since(day + timedelta(days=1))
        except (subprocess.SubprocessError, ValueError, OSError) as err:
            print(f"{day}: the tracker couldn't report it ({err}); stopping here", file=sys.stderr)
            break
        if start is None or end is None:
            print(f"{day}: too far back for ActivityWatch (only samples without labels); stopping here", file=sys.stderr)
            break
        first, rest = all_labels(start), all_labels(end)
        labels = {k: v - rest.get(k, 0) for k, v in first.items()}
        top = sorted(((k, v) for k, v in labels.items() if v >= 30), key=lambda kv: kv[1], reverse=True)[:HISTORY_LABELS]
        active = (start.get("active_screen_seconds") or 0) - (end.get("active_screen_seconds") or 0)
        out.append({
            "source": "laptop",
            "type": "laptop.day",
            "date": day.isoformat(),
            "active_seconds": max(0, round(active)),
            "labels": [{"label": k, "seconds": round(v)} for k, v in top],
            "hourly": hourly_of(start, day),
        })
        print(f"{day}: {round(active / 60)} min, {len(top)} labels", file=sys.stderr)
    return list(reversed(out))


def today_event():
    """Today so far, as the same laptop.day event `history()` sends for a
    whole day (upserted in place by date), or None without ActivityWatch."""
    now = datetime.now().astimezone()
    today = now.date()
    hours = max((now - local_midnight(today)).total_seconds() / 3600, 1 / 60)
    rep = report(hours, timeout=60, tries=2)
    if rep.get("activity_source") != "activitywatch":
        return None
    labels = all_labels(rep)
    top = sorted(((k, v) for k, v in labels.items() if v >= 30), key=lambda kv: kv[1], reverse=True)[:HISTORY_LABELS]
    active = rep.get("active_screen_seconds") or 0
    print(f"{today}: {round(active / 60)} min so far, {len(top)} labels", file=sys.stderr)
    return {
        "source": "laptop",
        "type": "laptop.day",
        "date": today.isoformat(),
        "active_seconds": max(0, round(active)),
        "labels": [{"label": k, "seconds": round(v)} for k, v in top],
        "hourly": hourly_of(rep, today),
    }


def send_day(event):
    token = EVENTS_TOKEN_FILE.read_text().strip()
    req = urllib.request.Request(
        EVENTS_URL,
        data=json.dumps(event).encode(),
        method="POST",
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
            "User-Agent": "laptop-widget-push",
        },
    )
    with urllib.request.urlopen(req, timeout=15) as resp:
        print(f"{event['date']}: sent, HTTP {resp.status}")


def main_history(args):
    i = args.index("--history")
    try:
        days = max(1, min(89, int(args[i + 1])))
    except (IndexError, ValueError):
        sys.exit("--history needs a number of days, e.g. --history 2")
    found = history(days)
    if "--print" in args:
        print(json.dumps(found, indent=2))
        return
    if not EVENTS_TOKEN_FILE.exists():
        sys.exit(f"{EVENTS_TOKEN_FILE} is missing: nothing sent")
    for event in found:
        send_day(event)


def main_today(args):
    try:
        event = today_event()
    except (subprocess.SubprocessError, ValueError, OSError) as err:
        sys.exit(f"today: the tracker couldn't report it ({err}); nothing sent")
    if event is None:
        print("today: tracker did not return activitywatch labels; nothing sent", file=sys.stderr)
        return
    if "--print" in args:
        print(json.dumps(event, indent=2))
        return
    if not EVENTS_TOKEN_FILE.exists():
        sys.exit(f"{EVENTS_TOKEN_FILE} is missing: nothing sent")
    send_day(event)


def main():
    args = sys.argv[1:]
    if "--history" in args:
        return main_history(args)
    if "--today" in args:
        return main_today(args)
    now, payload, _ = summary()
    if "--print" not in args and "--force" not in args and not changed(now, payload):
        print(f"unchanged ({payload['active_seconds']} s active), nothing pushed")
        return
    same_time = yesterday_until_now(now)
    if same_time is not None:  # the widget's Worker takes a number or no key
        payload["yesterday_seconds"] = same_time
    days = daily_totals(now, payload)
    payload["week"] = week_of(now, days)
    if "--print" in args:
        print(json.dumps(payload, indent=2))
        return
    push(payload)
    remember(now, payload, days)


if __name__ == "__main__":
    main()
