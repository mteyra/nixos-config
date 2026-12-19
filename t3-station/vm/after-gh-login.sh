#!/usr/bin/env bash
# after-gh-login.sh - run once, after `gh auth login` on the VM.
#   bash ~/station/vm/after-gh-login.sh mteyra/atlas mteyra/<other-repo> ...
# Sets git's identity to your own GitHub account (noreply address, so every
# commit counts on your contribution graph), lets git use gh for HTTPS auth,
# and clones the repos you name into ~/code.
set -euo pipefail

gh auth status >/dev/null 2>&1 || {
  echo "Not signed in. Run: gh auth login   (GitHub.com -> HTTPS -> Login with a web browser)" >&2
  exit 1
}
gh auth setup-git

login="$(gh api user --jq .login)"
uid="$(gh api user --jq .id)"
name="$(gh api user --jq '.name // .login')"
email="${uid}+${login}@users.noreply.github.com"

git config --global user.name "$name"
git config --global user.email "$email"
git config --global init.defaultBranch main
git config --global pull.rebase true
git config --global push.autoSetupRemote true
echo "git identity: $name <$email>"

mkdir -p "$HOME/code"
for repo in "$@"; do
  dest="$HOME/code/${repo##*/}"
  if [ -d "$dest/.git" ]; then
    echo "already cloned: $dest"
    continue
  fi
  gh repo clone "$repo" "$dest"
done
echo "Repos live in ~/code. Add each one as a project in T3 (Add project -> pick the folder on fau-dev)."
