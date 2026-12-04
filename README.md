# debian-setupper

One script to reproduce my Debian 13 (trixie) dev box: shell, terminal, toolchains and CLIs.

Also runs on other Debian and Ubuntu releases (tested on Ubuntu 26.04). It adapts instead of failing:

- apt and Docker repos follow the distro: `trixie-backports` only on trixie, `download.docker.com/linux/<debian|ubuntu>`
- packages a release doesn't offer (e.g. `python3.13-venv` on Ubuntu) are skipped with a warning
- if Docker CE has no packages for a brand-new release yet, the distro's `docker.io` is installed instead
- leftovers from an earlier run on the wrong distro (a Debian source on Ubuntu) are removed so `apt-get update` works again
- a box already connected to GitHub (gh logged in, SSH working, git identity set) skips the GitHub prompts

## Fresh box: paste this

Log in as your normal user (not root, with `sudo` rights) and paste the whole block below into the terminal.
It works over SSH, with no browser on the box:

1. installs `git` / `gh` if missing
2. creates an SSH key (`~/.ssh/github`) and a `github.com` entry in `~/.ssh/config`, or reuses the ones you have
3. logs in to GitHub: it prints a code, you enter it at **https://github.com/login/device** on any device (phone is fine)
4. uploads the SSH key to your GitHub account and trusts GitHub's host keys (fetched over HTTPS)
5. asks for your git `user.name` / `user.email` (Enter keeps the current value)
6. clones this repo to `~/projects/debian-setupper` (override with `DEST=...`) and runs `./install.sh`

Re-pasting is safe: every step checks first and skips what is already done.
Already connected to GitHub on this box? Then steps 2-5 are skipped and only the clone and install run.

<!-- bootstrap:start -->
```bash
bash <(cat <<'BOOTSTRAP'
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
BOOTSTRAP
)
```
<!-- bootstrap:end -->

> The block is `bootstrap.sh`, copied in by `scripts/sync-readme.sh`. Edit `bootstrap.sh`, not this README.

## Already cloned

```bash
./install.sh                      # everything, GitHub step included
./bootstrap.sh --github-only      # just fix / redo the GitHub side
```

Run as your normal user (it calls `sudo` where needed). Re-running is safe.
Skip any step with `SKIP_<STEP>=1`: `GITHUB`, `APT`, `DOCKER`, `OMZ`, `DOTFILES`, `CHSH`, `NODE`, `UV`, `CLAUDE`, `CLAUDE_LOGIN`.

```bash
SKIP_DOCKER=1 SKIP_CLAUDE=1 ./install.sh
```

Order: the interactive GitHub step runs first, then the long unattended install, then an offer to log in to
Claude Code (`claude auth login`). It ends with a ✓/✗ status list, and each ✗ shows the command that fixes it.

## What it sets up

| Area | Details |
|------|---------|
| GitHub | SSH key + `~/.ssh/config`, gh logged in (device flow, SSH protocol), key on your account, git identity |
| Shell | zsh as default shell, oh-my-zsh, powerlevel10k (classic / nerdfont-v3 / dark), plugins: `git zsh-autosuggestions zsh-syntax-highlighting command-not-found` |
| Terminal | tmux, nano, less, bash-completion |
| Apt tools | git curl wget unzip zip parted tcpdump net-tools lsof openssh-server python3-venv |
| Toolchains | build-essential (gcc/g++, make), pkgconf, tcc, Go (trixie-backports on trixie, the distro's elsewhere), Ruby + rake, gh |
| Network/security | tshark, suricata + suricata-update (service disabled by default), iodine, dns2tcp |
| Containers | Docker CE + buildx + compose plugin (distro `docker.io` if Docker CE doesn't support the release yet), user added to `docker` group |
| Node | nvm v0.40.3, Node LTS (default), latest npm, corepack shims (pnpm/yarn) in `~/.local/bin` |
| Python | uv in `~/.local/bin` |
| AI | Claude Code + `~/.claude/settings.json` + plugins (superpowers, caveman, frontend-design, context7, skill-creator, github, playwright, chrome-devtools-mcp) |

Dotfiles live in `dotfiles/`: `zshrc`, `p10k.zsh`, `gh-config.yml`, `claude-settings.json`.
Any file it replaces is first copied to `~/.debian-setupper-backup-<timestamp>/`.

## Not stored in the repo (on purpose)

SSH keys, gh / Claude auth tokens, shell history. The scripts create or ask for them on each box instead.
Two things remain manual:

- Log out and back in once, so the zsh default shell and the docker group take effect
- Set a Nerd Font (e.g. MesloLGS NF) in your terminal client so the p10k prompt renders; `p10k configure` re-runs the wizard

## Troubleshooting

- **`apt-get update`: "repository … trixie-backports … is not signed"** on Ubuntu: an older version of the script added a
  Debian source. Re-run `./install.sh`; it removes `/etc/apt/sources.list.d/backports.sources` itself.
- **`sudo: a password is required`** even though you have `NOPASSWD`: another sudoers rule for you needs a password.
  Run the script from a terminal (it asks once), or remove the extra rule.

- **`Permission denied (publickey)`**: ssh isn't offering the right key. Run `./bootstrap.sh --github-only`, or check `ssh -vT git@github.com`.
- **gh tries to open a browser**: ignore it. Open https://github.com/login/device yourself and enter the code gh printed.
- **Revoking access for a box**: GitHub → Settings → SSH keys (the key title is `<hostname> <date>`), and `gh auth logout` on the box.
