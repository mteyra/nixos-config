#!/usr/bin/env bash
# codex-permissions.sh - per-tool approvals for the agent desktop's MCP server.
#
#   bash ~/station/vm/codex-permissions.sh            # write, then validate
#   bash ~/station/vm/codex-permissions.sh --check    # show what would change
#
# T3 registers the desktop MCP server ("desktop", Settings -> Tools) for every
# provider, but T3's MCP settings have no per-tool approvals and T3 never writes a
# provider's config. Codex has them (config.toml, [mcp_servers.<name>.tools.<tool>]
# approval_mode). T3 adds its "desktop" entry to each Codex thread as a config layer
# that Codex merges over config.toml, so the modes written here reach T3 threads.
#
# The block is complete (command, args, env): Codex refuses to load a config.toml
# with a partial server entry, which would break plain `codex` too.
#
# Who answers an approval depends on the T3 thread's mode:
#   Supervised / Auto-accept edits -> you, in T3
#   Auto                            -> Codex's automatic reviewer (approves or denies)
#   Full access                     -> nobody asks (not used as a default here)
#
# Run after desktop.sh. Safe to run again: it replaces only its own marked block,
# backs up config.toml first, and restores the backup if Codex rejects the result.
set -euo pipefail

say()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33mwarning: %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31merror: %s\033[0m\n' "$*" >&2; exit 1; }

[ "$(id -u)" -ne 0 ] || die "run this as your normal user, not root"
export PATH="$HOME/.local/bin:$PATH"
XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
CODEX_HOME="${CODEX_HOME:-$HOME/.codex}"   # T3 uses this unless its Codex "CODEX_HOME path" is set
config="$CODEX_HOME/config.toml"
cu="$HOME/.local/bin/computer-use-linux"
begin='# >>> t3-station desktop MCP approvals >>>'
end='# <<< t3-station desktop MCP approvals <<<'
check_only=false
[ "${1:-}" = --check ] && check_only=true

[ -x "$cu" ] || warn "$cu is missing; run desktop.sh first (the block is still written)"

# approve: never asks. auto: asks for risky tools (by the tool's own annotations)
# and allows "approve for this session". prompt: asks every time, one call at a time.
APPROVE="screenshot list_windows list_apps focused_window get_app_state get_tree_page doctor activate_window move_window resize_window scroll"
SESSION="click press_key type_text drag perform_action set_value"
ALWAYS_ASK="run_batch setup_accessibility setup_window_targeting"

block() {
  printf '%s\n' "$begin"
  cat <<EOF
# Managed by ~/station/vm/codex-permissions.sh: edit the lists there and re-run.
# Same server T3 registers as "desktop"; T3's copy is merged over this one.
#   approve = never asks (read-only views and window layout)
#   auto    = asks for risky tools; "approve for this session" allowed
#   prompt  = asks every time; no session-wide approval
[mcp_servers.desktop]
command = "$cu"
args = ["mcp"]
env = { DISPLAY = ":1", XDG_RUNTIME_DIR = "$XDG_RUNTIME_DIR", DBUS_SESSION_BUS_ADDRESS = "unix:path=$XDG_RUNTIME_DIR/bus" }
# Tools not listed below (for example, new ones in a later release) always ask.
default_tools_approval_mode = "prompt"
EOF
  local t
  for t in $APPROVE;    do printf '\n[mcp_servers.desktop.tools.%s]\napproval_mode = "approve"\n' "$t"; done
  for t in $SESSION;    do printf '\n[mcp_servers.desktop.tools.%s]\napproval_mode = "auto"\n' "$t"; done
  for t in $ALWAYS_ASK; do printf '\n[mcp_servers.desktop.tools.%s]\napproval_mode = "prompt"\n' "$t"; done
  printf '%s\n' "$end"
}

# The current file without our block.
current_rest() {
  [ -f "$config" ] || return 0
  awk -v b="$begin" -v e="$end" '$0==b{skip=1; next} $0==e{skip=0; next} !skip' "$config"
}

# A hand-written [mcp_servers.desktop...] table outside the block would clash.
if current_rest | grep -q -E '^[[:space:]]*\[[[:space:]]*mcp_servers\.desktop([].])'; then
  die "$config already defines [mcp_servers.desktop] outside the managed block; merge it by hand"
fi

new="$(mktemp)"
trap 'rm -f "$new"' EXIT
{
  rest="$(current_rest)"
  if [ -n "$rest" ]; then printf '%s\n\n' "$rest"; fi
  block
} > "$new"

if [ -f "$config" ] && cmp -s "$new" "$config"; then
  echo "$config is already up to date"
  $check_only && exit 0
elif $check_only; then
  diff -u "$config" "$new" 2>/dev/null || diff -u /dev/null "$new" || true
  exit 0
else
  say "Writing $config"
  install -d -m 700 "$CODEX_HOME"
  backup=""
  if [ -f "$config" ]; then
    backup="$config.bak.$(date +%Y%m%d%H%M%S)"
    cp -p "$config" "$backup"
    chmod 600 "$backup"
    echo "backup: $backup"
  fi
  install -m 600 "$new" "$config"
fi

say "Validating with Codex"
codex_bin="$(command -v codex || true)"
if [ -z "$codex_bin" ]; then
  warn "codex is not installed yet; validate later with: codex mcp get desktop"
  exit 0
fi
if ! "$codex_bin" mcp get desktop </dev/null; then
  if [ -n "${backup:-}" ]; then cp -p "$backup" "$config"; warn "Codex rejected the file; restored $backup"
  else rm -f "$config"; warn "Codex rejected the file; removed it"; fi
  die "config.toml was not accepted by Codex"
fi
"$codex_bin" sandbox -- /bin/true </dev/null && echo "codex sandbox: ok" \
  || warn "codex sandbox -- /bin/true failed (see bootstrap.sh step 2)"

cat <<EOF

Done. New T3 threads pick this up; threads already open keep their old settings.
  Always allowed:  $APPROVE
  Session-able:    $SESSION
  Always ask:      $ALWAYS_ASK
EOF
