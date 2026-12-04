#!/usr/bin/env bash
# debian-setupper bootstrap: GitHub SSH key + gh login + git identity, then clone and run install.sh.
# Fresh box: paste the block from the README. Inside the repo: ./bootstrap.sh [--github-only]
# Safe to re-run: every step checks first. Works over SSH (no local browser needed).
# Keep this file free of tabs and of "!" followed by a non-space: it is pasted into an interactive shell.
set -euo pipefail

REPO="DeTumer/debian-setupper"
DEST="${DEST:-$HOME/projects/debian-setupper}"
NEW_KEY="$HOME/.ssh/github"

say()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[warn] %s\033[0m\n' "$*" >&2; }

# ssh -T exits 1 even on success, so match the greeting instead of piping (pipefail).
ssh_ok() { local out; out="$(ssh -T -o BatchMode=yes git@github.com 2>&1 || true)"; [[ "$out" == *"successfully authenticated"* ]]; }

need_tools() {
  local missing=()
  command -v git >/dev/null || missing+=(git)
  command -v gh  >/dev/null || missing+=(gh)
  command -v ssh >/dev/null || missing+=(openssh-client)
  [[ ${#missing[@]} -eq 0 ]] && return
  say "installing ${missing[*]}"
  sudo apt-get update -qq
  sudo apt-get install -y "${missing[@]}"
}

ssh_key() {
  mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
  # Reuse an existing "Host github.com" entry (and its key); otherwise create both.
  if ! grep -qsE '^[[:space:]]*Host[[:space:]].*github\.com([[:space:]]|$)' "$HOME/.ssh/config"; then
    say "SSH key + ~/.ssh/config entry for github.com"
    [[ -f "$NEW_KEY" ]] || ssh-keygen -q -t ed25519 -N '' -C "$USER@$(hostname)" -f "$NEW_KEY"
    printf '\nHost github.com\n    User git\n    IdentityFile %s\n    IdentitiesOnly yes\n' "$NEW_KEY" >> "$HOME/.ssh/config"
    chmod 600 "$HOME/.ssh/config"
  fi
  local key; key="$(ssh -F "$HOME/.ssh/config" -G github.com 2>/dev/null | awk '$1 == "identityfile" {print $2; exit}')"
  PUB_KEY="${key/#\~/$HOME}.pub"
  [[ -f "$PUB_KEY" ]] || { warn "no public key at $PUB_KEY"; exit 1; }
}

# Device flow: gh prints a code; approve it at https://github.com/login/device on any device.
gh_login() {
  if gh auth status -h github.com >/dev/null 2>&1; then return; fi
  say "GitHub login: open https://github.com/login/device on any device and enter the code below"
  BROWSER=false gh auth login -h github.com -p ssh -w -s admin:public_key </dev/null
}

known_hosts() {
  ssh-keygen -F github.com >/dev/null 2>&1 && return
  # Host keys fetched over authenticated HTTPS, so no blind "yes" to the fingerprint prompt.
  gh api meta --jq '.ssh_keys[]' | sed 's/^/github.com /' >> "$HOME/.ssh/known_hosts"
}

upload_key() {
  ssh_ok && return
  local status; status="$(gh auth status -h github.com 2>&1 || true)"
  if [[ "$status" != *admin:public_key* ]]; then
    say "gh needs permission to add SSH keys: approve the code below at https://github.com/login/device"
    say "(press Enter when gh asks to open a browser)"
    BROWSER=false gh auth refresh -h github.com -s admin:public_key
  fi
  say "uploading $PUB_KEY to your GitHub account"
  gh ssh-key add "$PUB_KEY" --title "$(hostname) $(date +%F)"
  ssh_ok || { warn "GitHub still rejects the SSH key: check 'ssh -vT git@github.com'"; exit 1; }
}

git_identity() {
  local field cur val
  # Already set (e.g. a box that was connected before): keep it, no prompt. Change it with git config.
  if git config --global user.name >/dev/null && git config --global user.email >/dev/null; then
    echo "git identity: $(git config --global user.name) <$(git config --global user.email)>"; return
  fi
  if ! { : </dev/tty; } 2>/dev/null; then warn "no terminal: skipping git identity prompt"; return; fi
  say "git identity (Enter keeps the value in brackets)"
  for field in name email; do
    cur="$(git config --global "user.$field" || true)"
    [[ -n "$cur" ]] && continue
    read -rp "  user.$field [$cur]: " val </dev/tty
    val="${val:-$cur}"
    if [[ -n "$val" ]]; then git config --global "user.$field" "$val"; else warn "user.$field left empty"; fi
  done
}

github_setup() {
  need_tools
  # Box already connected (gh logged in, SSH works): nothing to set up but a missing git identity.
  if gh auth status -h github.com >/dev/null 2>&1 && ssh_ok; then
    say "GitHub already connected: $(gh api user --jq .login) via SSH"
    git_identity
    return
  fi
  ssh_key
  gh_login
  known_hosts
  upload_key
  gh auth setup-git >/dev/null   # HTTPS clones of other repos use gh's token too
  git_identity
  say "GitHub ready: $(gh api user --jq .login) via SSH"
}

github_setup
[[ "${1:-}" == --github-only ]] && exit 0

if [[ -d "$DEST/.git" ]]; then
  say "updating $DEST"; git -C "$DEST" pull --ff-only
else
  say "cloning $REPO into $DEST"; mkdir -p "$(dirname "$DEST")"; git clone "git@github.com:$REPO.git" "$DEST"
fi
cd "$DEST"
SKIP_GITHUB=1 ./install.sh
