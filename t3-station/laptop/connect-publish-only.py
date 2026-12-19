#!/usr/bin/env python3
"""User-run X1-local notification setup; never installs or restarts T3.

Public identifiers come from the pinned T3 v0.1.16 .env.example. Account
authorization happens in the user's terminal. No credentials enter this repo.
The temporary user drop-in avoids switching unrelated pending NixOS changes.
"""

import getpass
import json
import os
from pathlib import Path
import socket
import subprocess
import sys


def main():
    commands = {
        "setup": ["link", "--publish-only", "--headless"],
        "status": ["status"],
        "unlink": ["unlink"],
        "help": ["link", "--help"],
    }
    if len(sys.argv) != 2 or sys.argv[1] not in commands:
        sys.exit("Usage: python3 connect-publish-only.py {setup|status|unlink|help}")
    if socket.gethostname() != "X1" or getpass.getuser() != "haunted":
        sys.exit("Run as haunted on X1. This helper is only for X1-local.")

    public = json.loads(Path(__file__).with_name("connect-public.json").read_text())
    environment = {**os.environ, **public, "T3CODE_HOME": "/home/haunted/.t3"}
    dropin = Path("/home/haunted/.config/systemd/user/t3code.service.d/50-connect-public.conf")
    contents = "# Public T3 Connect application configuration; no credentials.\n[Service]\n"
    contents += "".join(f'Environment="{key}={value}"\n' for key, value in public.items())
    setup = sys.argv[1] == "setup"
    if setup and (dropin.exists() or dropin.is_symlink()):
        if dropin.is_symlink() or dropin.read_text() != contents:
            sys.exit(f"Refusing to overwrite an existing different drop-in: {dropin}")

    status = sys.argv[1] == "status"
    result = subprocess.run(
        ["/run/current-system/sw/bin/t3", "connect", *commands[sys.argv[1]],
         "--base-dir", "/home/haunted/.t3"],
        env=environment,
        capture_output=status,
        text=status,
    )
    if status:
        for line in result.stdout.splitlines():
            print("Next: Run this helper with 'setup' for publish-only authorization."
                  if line.startswith("Next: Run `t3 connect link") else line)
        if result.stderr:
            print(result.stderr, file=sys.stderr, end="")
    if result.returncode:
        return result.returncode
    if setup:
        dropin.parent.mkdir(parents=True, exist_ok=True)
        if not dropin.exists():
            with dropin.open("x") as output:
                output.write(contents)
        subprocess.run(["systemctl", "--user", "daemon-reload"], check=True)
        print("\nPublish-only authorization saved. The running T3 service was NOT restarted.")
        print("After all X1-local work and this setup conversation finish, run:")
        print("  systemctl --user restart t3code")
        print("Then run this helper with 'status'; require publish-only and no managed tunnel.")
        print("On iPhone, sign in to the same T3 Connect account and enable Device Notifications.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
