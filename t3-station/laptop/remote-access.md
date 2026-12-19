# X1-local: private iPhone access

Setup checked on 2026-12-13. X1-local is reachable at
<https://x1.<tailnet>.ts.net/>. The iPhone was paired and the owner confirmed
it works over mobile data with Wi-Fi off and Tailscale connected.

## What is running

The original Nix-installed T3 0.1.16 and `t3code.service` remain in place.
T3 runs as haunted on `127.0.0.1:3773`, with `NoNewPrivileges=yes`, tied to
the graphical session. Stay logged in; locking and logging out are different.
The local application remains at <http://127.0.0.1:3773/>.

The owner enabled persistent private HTTPS with:

```sh
sudo tailscale serve --bg --https=443 http://127.0.0.1:3773
```

No agent sudo was used. No Tailscale operator privileges were added. Serve
runs in tailscaled, persists across daemon/machine restarts, and forwards to
the existing T3 service. No new T3 service or LAN bind was created. No NixOS
rebuild/switch was performed, avoiding unrelated pending configuration changes.

Checked:

- Local and private HTTPS root pages return HTTP 200; TLS certificate verification succeeds.
- TCP 3773 listens only on loopback. HTTPS listens only on X1's Tailscale
  IPv4/IPv6 addresses, not its LAN/public interfaces.
- `tailscale serve status --json` contains only the HTTPS 443 proxy above;
  there is no `AllowFunnel` entry. `tailscale funnel status` labels it tailnet only.
- On both routes, `/api/auth/session` reports `authenticated: false` without
  credentials; `/api/auth/websocket-ticket` returns 401. The private
  `/ws?orchestrationProtocol=2` endpoint also returns 401 without credentials.
  Serving the static application with HTTP 200 does not grant control.
- The existing T3 process was not restarted during setup.
- No fau-dev commands, cross-machine environment links, or delegation were used.

## Access boundaries

There are two gates: Tailscale network access and T3 client pairing. A permitted
tailnet device still needs a T3 session. Pairing grants substantial control as
haunted; protect the phone and revoke its T3 session if it is lost.

The existing Nix firewall trusts `tailscale0`; it was not changed. Private
Serve does not mean iPhone-only access. The tailnet's ACLs/grants determine
which tailnet members can reach X1:443. The effective packet filter could not
be inspected as haunted (tailscaled requires administrator access). The owner
can inspect it without changing anything:

```sh
sudo tailscale debug netmap | jq '.PacketFilter'
```

Review the existing policy in <https://login.tailscale.com/admin/acls> if
iPhone-only network access is desired. Do not replace the tailnet policy or
remove rules used by fau-dev. No ACL restriction beyond the existing policy
was added or claimed. HTTPS certificates make the certificate hostname public
in certificate-transparency logs; they do not make the application public.

## Pairing another time

1. Connect the iPhone's Tailscale app to the same tailnet and allow mobile data.
2. On X1, as haunted, run:

   ```sh
   t3 pair --tailscale --label 'iPhone X1-local' --ttl 5m
   ```

3. Use Add environment / Scan QR in the T3 iPhone app. Scan privately within
   five minutes. Do not paste the pairing URL, QR or token into chat or logs.
   The command reuses the already-working Serve mapping without needing an
   operator grant. Do not follow an operator-grant suggestion if Serve breaks;
   inspect and repair the specific Serve mapping yourself instead.
4. Confirm the selected environment is **X1-local**. Turn iPhone Wi-Fi off,
   keep Tailscale on, and open the environment over mobile data.

Adding the phone as a client is distinct from linking X1-local and fau-dev
for agent delegation. No such machine-to-machine link is required.

## Publish-only completion notifications

Tailscale alone does not deliver iOS background push. Both the phone and host
must use the same T3 Connect account, and the host must publish agent activity.
Private control continues over Tailscale.

The Nix build lacks upstream's public Connect identifiers. `connect-public.json`
supplies the three public values from the pinned v0.1.16 `.env.example`.
These are application identifiers, **not account secrets**. `t3-station.nix`
now supplies them to the same service on a future normal NixOS activation;
merely supplying them does not authorize an account or start a tunnel.

The owner completed this authorization command:

```sh
python3 /etc/nixos/t3-station/laptop/connect-publish-only.py setup
```

Verified afterward: `Exposure: publish-only`, `Authorization: stored credential`,
`Publish agent activity: enabled`, and `Environment link: pending server startup`.

It runs the Nix CLI's `t3 connect link --publish-only --headless`, explicitly
against `/home/haunted/.t3`. T3 stores the account credential in its existing
credential storage, sets link mode to `publish_only`, and enables Publish
agent activity. The helper adds only the public environment values in:

`/home/haunted/.config/systemd/user/t3code.service.d/50-connect-public.conf`

This drop-in preserves ExecStart, the Nix package, loopback binding, service
hardening and all power settings. It allows activation without a full NixOS
switch. It survives reboot. The helper reloads user unit definitions but does
not restart T3. After a later NixOS activation includes the same values, the
drop-in is redundant and can be removed separately.

**Remaining activation, after this conversation and all X1-local jobs finish:**

```sh
systemctl --user restart t3code
python3 /etc/nixos/t3-station/laptop/connect-publish-only.py status
```

This briefly disconnects X1-local clients. It does not operate on fau-dev.
Require `Exposure: publish-only`, `Publish agent activity: enabled`, and a
provisioned environment link. A cloudflared executable being installed is
not a running tunnel; publish-only skips tunnel startup in this T3 version.
Do not run plain `t3 connect`, plain `t3 connect link`, `t3 up`, `t3 service
install`, or `t3 update`. Keep managed remote access off.

On iPhone, sign in to the same Connect account, retain the paired Tailscale
route, enable Settings → Notifications → Device Notifications, and allow iOS
notifications. Publish agent activity should be enabled for X1-local. Test
with a harmless local task, then background the iPhone app and check its
completion alert. Alerts while the mobile app is foregrounded are normally
muted. **Delivery and post-restart provisioning remain to be tested.**

## Existing sleep behavior — unchanged

The active logind properties agree with `modules/shared/sleep.nix`:

| Condition | Existing lid-close action | Explicit terminal command |
| --- | --- | --- |
| Battery, not docked | suspend-then-hibernate | `systemctl --no-ask-password --check-inhibitors=yes suspend-then-hibernate` |
| AC power, not docked | suspend | `systemctl --no-ask-password --check-inhibitors=yes suspend` |
| Docked | ignore | No sleep action reproduces docked lid-close; it intentionally does nothing. |

On battery, suspend-then-hibernate starts S3 deep sleep and lets the existing
systemd low-battery/wakeup logic decide when to hibernate. `HibernateDelaySec`
is unset; there is no newly imposed delay. `HibernateOnACPower=no` and
`MemorySleepMode=deep` remain set. The 16 GiB disk swapfile and zram are active.
The source comments describe an approximately 5% battery-alarm transition;
this setup did not test a real suspend/hibernate cycle or its exact threshold.

**The requested 4% emergency hibernation does not match the active baseline:**
`/etc/UPower/UPower.conf` has `PercentageAction=4` and
`CriticalPowerAction=PowerOff`; UPower's `GetCriticalAction` also returns
`PowerOff`. This was preserved exactly, not silently corrected.

Noctalia has `general.lockOnSuspend=false` and `idle.enabled=false`.
There is no lock command in the active NixOS pre-sleep hook. Thus the existing
lid action does not add a lock step; these commands do not either. Existing
IrisGuard lock/unlock hooks remain untouched. If the screen is already locked,
this setup does not unlock it.

`ai-lid-guard.service` exists and is enabled but was **inactive/dead** during
inspection. Its source supports delaying closed-lid sleep while AI work runs,
then releasing the lid inhibitor and issuing the same logind action as a
fallback. It was not started, stopped, changed, or relied on by this setup.
**Leave the lid open and the graphical session logged in when leaving X1
available for remote work.** This task does not guarantee awake operation with
the lid shut and adds no keep-awake mechanism.

## Explicit sleep from the iPhone

Run the matching command above in the **X1-local terminal** after local agent
runs finish. To determine AC state without changing anything:

```sh
busctl get-property org.freedesktop.UPower /org/freedesktop/UPower org.freedesktop.UPower OnBattery
```

`b true` means use suspend-then-hibernate; `b false` means use suspend.
Do not use plain suspend on battery if the goal is the existing later
hibernation behavior.

Read-only checks showed Polkit authorizes **the actual T3 service process**
for `org.freedesktop.login1.suspend` and `.hibernate` without authentication.
The user has an active local graphical session. No sudo or policy changes are
needed under those conditions. Permission can change after logout/session
changes, so the commands explicitly refuse to ask for a password.

T3 already holds a `sleep` block inhibitor while agents are working. During
this setup, logind's CanSuspend/CanHibernate/CanSuspendThenHibernate queries
reported `inhibited`. Polkit requires administrator authentication to ignore
that inhibitor. `--check-inhibitors=yes` intentionally honors it; no override,
inhibitor termination, timer, or deferred sleep job is part of this setup.

An instruction you can send to the agent is:

> On X1-local only, I explicitly request sleep now. Read AC/battery state and
> current sleep inhibitors. Use the existing lid-close sleep action:
> `systemctl --no-ask-password --check-inhibitors=yes suspend-then-hibernate`
> on battery, or `systemctl --no-ask-password --check-inhibitors=yes suspend`
> on AC. Preserve the existing locking behavior. If inhibited or unauthorized,
> report that and stop. Do not bypass anything, use sudo, change settings,
> schedule later sleep, or touch fau-dev.

The agent's own active turn may keep T3's inhibitor present. In that case,
wait for the turn to finish and issue the appropriate command yourself in the
mobile terminal. This is the reliable route under the unchanged policies.
No actual sleep was triggered during setup. Once asleep, X1-local is
unreachable until the laptop wakes through its existing mechanisms; no remote
wake was installed.

Baseline SHA-256 comparisons confirmed that power, sleep, lid-guard, Noctalia,
Polkit, T3 package configuration, and the active base service unit were unchanged.
Only the T3 module's public Connect environment configuration was edited among
the pre-existing configuration files. Nix parsing, Python syntax, upstream
public-identifier matching, and Git whitespace checks passed.

## Revoke access and rollback

For just the iPhone: on X1-local, open Settings → Sharing & access and revoke
that device's session. Or inspect and revoke the matching session by ID:

```sh
t3 auth session list
t3 auth session revoke SESSION_ID
```

Also revoke any unused pairing grants using `t3 auth pairing list` and
`t3 auth pairing revoke PAIRING_ID`. Revoking a grant alone does not substitute
for revoking an already-created client session. Remove a lost phone from the
tailnet in the Tailscale admin console as well.

To remove X1's private HTTPS mapping, the owner runs:

```sh
sudo tailscale serve --https=443 --set-path=/ off
tailscale serve status --json
tailscale funnel status
```

This leaves `http://127.0.0.1:3773` and the Nix service available locally.
Use the targeted removal rather than resetting all Serve configuration.

To disable this host's publish-only Connect registration:

```sh
python3 /etc/nixos/t3-station/laptop/connect-publish-only.py unlink
```

Do this for **X1-local**, not account-wide logout/deregistration of other hosts.
Check the result; if offline, complete X1-local deregistration from the Connect
account page when reachable. Keep the helper and public values until unlinking
has succeeded.

For complete removal of the added public configuration, delete only
`~/.config/systemd/user/t3code.service.d/50-connect-public.conf`, run
`systemctl --user daemon-reload`, and restart `t3code` after X1-local work is
idle. In `t3-station.nix`, restore the single line
`environment.T3CODE_HOME = "%h/.t3";` in place of the public-JSON merge.
Remove the two new Connect files if no longer needed. Do not revert whole
files or switch unrelated pending power configuration. If the declarative
Connect environment was already activated, remove it in a separately reviewed
normal NixOS activation too.

## References

- [Tailscale Serve command](https://tailscale.com/docs/reference/tailscale-cli/serve)
- [Tailscale HTTPS and certificate transparency](https://tailscale.com/docs/how-to/set-up-https-certificates)
- [T3 remote access and revocation](https://t3.codes/docs/remote-access)
- [T3 mobile notification requirements](https://t3.codes/docs/mobile-notifications)
- The installed v0.1.16 source: `.env.example`, `apps/server/src/cloud/publicConfig.ts`,
  `apps/server/src/cli/connect.ts`, `apps/server/src/cli/pair.ts`, and
  `apps/server/src/background/KeepAwake.ts` in the pinned Nix source.
