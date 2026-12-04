#!/usr/bin/env bash
# debian-setupper: reproduce the debdev shell, terminal and tooling setup.
# Built for Debian 13 (trixie); adapts to other Debian/Ubuntu releases (repos, missing packages, leftovers).
# Idempotent: safe to re-run. Skip any step with SKIP_<STEP>=1, e.g. SKIP_DOCKER=1 ./install.sh
# Interactive bits (GitHub login, git identity) run first; Claude login is offered at the end.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOT="$REPO_DIR/dotfiles"
BACKUP_DIR="$HOME/.debian-setupper-backup-$(date +%Y%m%d-%H%M%S)"
NVM_VERSION="v0.40.3"
export DEBIAN_FRONTEND=noninteractive

APT_PACKAGES=(
  # shell / terminal
  zsh tmux git curl wget ca-certificates gnupg command-not-found bash-completion nano less lsof
  # system utils
  unzip zip parted tcpdump net-tools python3-venv openssh-server sudo
  # toolchains
  build-essential pkgconf tcc manpages-dev ruby-full rake gh
  # network / security tooling
  tshark suricata suricata-update iodine dns2tcp
)
DOCKER_PACKAGES=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin)
CLAUDE_PLUGINS=(frontend-design superpowers context7 skill-creator github playwright chrome-devtools-mcp)

log()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[warn] %s\033[0m\n' "$*" >&2; }
skip() { local v="SKIP_$1"; [[ "${!v:-0}" == 1 ]] && { log "skip $1"; return 0; }; return 1; }

backup() { # backup <file>: move an existing file aside before overwriting
  [[ -e "$1" ]] || return 0
  cmp -s "$1" "$2" 2>/dev/null && return 0
  mkdir -p "$BACKUP_DIR"; cp -a "$1" "$BACKUP_DIR/"; echo "backed up $1 -> $BACKUP_DIR/"
}
install_file() { backup "$2" "$1"; mkdir -p "$(dirname "$2")"; cp "$1" "$2"; }

preflight() {
  [[ $EUID -ne 0 ]] || { echo "Run as your normal user (sudo is used where needed)."; exit 1; }
  . /etc/os-release
  OS_ID="${ID:-}" OS_CODENAME="${VERSION_CODENAME:-}"
  [[ "$OS_ID" == debian || "$OS_ID" == ubuntu ]] || { echo "Unsupported OS: ${PRETTY_NAME:-unknown} (needs Debian or Ubuntu)."; exit 1; }
  [[ "${VERSION_CODENAME:-}" == trixie ]] || warn "Built for Debian 13 trixie; found ${PRETTY_NAME:-unknown}. Continuing with $OS_ID repos."
  sudo -n true 2>/dev/null || sudo -v   # -v alone prompts even with NOPASSWD if another rule needs a password
  mkdir -p "$HOME/.local/bin"
  heal_apt_sources
}

# Undo what an earlier run on the wrong distro left behind, so apt-get update works again.
heal_apt_sources() {
  local f=/etc/apt/sources.list.d/backports.sources
  if [[ "$OS_ID" != debian && -f "$f" ]] && grep -qs 'deb.debian.org' "$f"; then
    warn "removing Debian backports source left on $PRETTY_NAME by an earlier run ($f)"
    sudo rm -f "$f"
  fi
  f=/etc/apt/sources.list.d/docker.sources
  if [[ -f "$f" ]] && ! grep -qs "download.docker.com/linux/$OS_ID\$" "$f"; then
    warn "removing Docker source for another distro ($f); it is re-added below"
    sudo rm -f "$f"
  fi
}

# Keep only packages this release offers, so one missing name doesn't abort the whole install.
available() {
  local p c
  for p in "$@"; do
    c="$(apt-cache policy "$p" 2>/dev/null | awk '/Candidate:/ {print $2}')"
    if [[ -z "$c" || "$c" == "(none)" ]]; then
      warn "package not available on $PRETTY_NAME, skipped: $p"
    else
      printf '%s\n' "$p"
    fi
  done
}

apt_base() {
  skip APT && return
  log "apt: packages"
  # trixie only: backports for a newer Go. Never add Debian repos to Ubuntu (unsigned there, breaks apt).
  if [[ "$OS_CODENAME" == trixie ]] && ! grep -rqs 'trixie-backports' /etc/apt/sources.list /etc/apt/sources.list.d/; then
    sudo tee /etc/apt/sources.list.d/backports.sources >/dev/null <<'EOF'
Types: deb
URIs: http://deb.debian.org/debian
Suites: trixie-backports
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF
  fi
  echo 'wireshark-common wireshark-common/install-setuid boolean false' | sudo debconf-set-selections
  sudo apt-get update
  local pkgs; mapfile -t pkgs < <(available "${APT_PACKAGES[@]}")
  sudo -E apt-get install -y "${pkgs[@]}"
  if [[ "$OS_CODENAME" == trixie ]]; then sudo -E apt-get install -y -t trixie-backports golang-go
  else sudo -E apt-get install -y golang-go; fi
  # Don't leave an IDS running on a fresh box; start it explicitly when needed.
  sudo systemctl disable --now suricata >/dev/null 2>&1 || true
  sudo apt-get update >/dev/null 2>&1 || true   # refresh command-not-found index
}

docker_ce() {
  skip DOCKER && return
  log "docker CE"
  local codename="$OS_CODENAME"
  # Brand-new releases can appear before Docker publishes packages for them: use the distro's docker.io then.
  if ! curl -fsI "https://download.docker.com/linux/$OS_ID/dists/$codename/Release" >/dev/null 2>&1; then
    warn "Docker CE has no packages for $OS_ID $codename yet: installing the distro's docker.io instead"
    sudo rm -f /etc/apt/sources.list.d/docker.sources
    local pkgs; mapfile -t pkgs < <(available docker.io docker-buildx docker-compose-v2)
    sudo -E apt-get install -y "${pkgs[@]}"
    sudo usermod -aG docker "$USER"
    return
  fi
  sudo install -m 0755 -d /etc/apt/keyrings
  [[ -f /etc/apt/keyrings/docker.asc ]] || \
    sudo curl -fsSL https://download.docker.com/linux/$OS_ID/gpg -o /etc/apt/keyrings/docker.asc
  sudo chmod a+r /etc/apt/keyrings/docker.asc
  sudo tee /etc/apt/sources.list.d/docker.sources >/dev/null <<EOF
Types: deb
URIs: https://download.docker.com/linux/$OS_ID
Suites: $codename
Components: stable
Signed-By: /etc/apt/keyrings/docker.asc
EOF
  sudo apt-get update
  sudo -E apt-get install -y "${DOCKER_PACKAGES[@]}"
  sudo usermod -aG docker "$USER"
}

oh_my_zsh() {
  skip OMZ && return
  log "oh-my-zsh + powerlevel10k + plugins"
  if [[ ! -d "$HOME/.oh-my-zsh" ]]; then
    RUNZSH=no CHSH=no KEEP_ZSHRC=yes sh -c \
      "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended
  fi
  local custom="$HOME/.oh-my-zsh/custom" name url
  while read -r name url; do
    if [[ -d "$custom/$name/.git" ]]; then git -C "$custom/$name" pull -q --ff-only || true
    else git clone -q --depth=1 "$url" "$custom/$name"; fi
  done <<'EOF'
themes/powerlevel10k https://github.com/romkatv/powerlevel10k.git
plugins/zsh-autosuggestions https://github.com/zsh-users/zsh-autosuggestions.git
plugins/zsh-syntax-highlighting https://github.com/zsh-users/zsh-syntax-highlighting.git
EOF
}

dotfiles() {
  skip DOTFILES && return
  log "dotfiles"
  install_file "$DOT/zshrc"         "$HOME/.zshrc"
  install_file "$DOT/p10k.zsh"      "$HOME/.p10k.zsh"
  install_file "$DOT/gh-config.yml" "$HOME/.config/gh/config.yml"
}

default_shell() {
  skip CHSH && return
  local zsh_path; zsh_path="$(command -v zsh)"
  if [[ "$(getent passwd "$USER" | cut -d: -f7)" != "$zsh_path" ]]; then
    log "default shell -> zsh"; sudo chsh -s "$zsh_path" "$USER"
  fi
}

node_nvm() {
  skip NODE && return
  log "nvm + node LTS"
  export NVM_DIR="$HOME/.nvm"
  [[ -s "$NVM_DIR/nvm.sh" ]] || \
    curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/$NVM_VERSION/install.sh" | PROFILE=/dev/null bash
  set +u; . "$NVM_DIR/nvm.sh"
  nvm install --lts --latest-npm
  nvm alias default 'lts/*'
  command -v corepack >/dev/null || npm install -g corepack   # not bundled since Node 25
  corepack enable --install-directory "$HOME/.local/bin"   # pnpm / yarn shims
  set -u
}

uv_tool() {
  skip UV && return
  log "uv"
  command -v uv >/dev/null || [[ -x "$HOME/.local/bin/uv" ]] || \
    curl -LsSf https://astral.sh/uv/install.sh | env UV_NO_MODIFY_PATH=1 sh
}

claude_code() {
  skip CLAUDE && return
  log "Claude Code + settings + plugins"
  [[ -x "$HOME/.local/bin/claude" ]] || curl -fsSL https://claude.ai/install.sh | bash
  local settings="$HOME/.claude/settings.json" claude="$HOME/.local/bin/claude" p
  install_file "$DOT/claude-settings.json" "$settings"   # backs up the user's own settings
  "$claude" plugin marketplace add anthropics/claude-plugins-official >/dev/null 2>&1 || true
  "$claude" plugin marketplace add juliusbrussee/caveman >/dev/null 2>&1 || true
  for p in "${CLAUDE_PLUGINS[@]/%/@claude-plugins-official}" caveman@caveman; do
    "$claude" plugin install "$p" >/dev/null 2>&1 && echo "plugin: $p" || warn "plugin install failed: $p (retry after 'claude' login)"
  done
  cp "$DOT/claude-settings.json" "$settings"   # plugin commands rewrite it; restore canonical copy
}

github() { # SSH key, gh device-flow login, key upload, git identity (interactive, so it runs first)
  skip GITHUB && return
  log "GitHub: SSH key, gh login, git identity"
  "$REPO_DIR/bootstrap.sh" --github-only
}

claude_logged_in() { local s; s="$("$HOME/.local/bin/claude" auth status 2>/dev/null || true)"; [[ "$s" == *'"loggedIn": true'* ]]; }

claude_login() {
  skip CLAUDE || skip CLAUDE_LOGIN && return
  [[ -x "$HOME/.local/bin/claude" ]] || return 0
  claude_logged_in && return
  { : </dev/tty; } 2>/dev/null || { warn "no terminal: run 'claude auth login' later"; return; }
  local ans; read -rp "Log in to Claude Code now? [Y/n] " ans </dev/tty
  [[ "${ans,,}" == n* ]] && return
  "$HOME/.local/bin/claude" auth login </dev/tty || warn "Claude login failed; run 'claude auth login' later"
}

summary() { # final health check instead of a to-do list
  local ok=0 todo=0 out
  check() { if eval "$2" >/dev/null 2>&1; then printf '  \033[32m✓\033[0m %s\n' "$1"; ok=$((ok+1));
            else printf '  \033[31m✗\033[0m %s  ->  %s\n' "$1" "$3"; todo=$((todo+1)); fi; }
  log "status ($PRETTY_NAME)"
  out="$(ssh -T -o BatchMode=yes git@github.com 2>&1 || true)"
  check "GitHub SSH"          '[[ "$out" == *"successfully authenticated"* ]]' "./bootstrap.sh --github-only"
  check "gh logged in"        'gh auth status -h github.com'                    "./bootstrap.sh --github-only"
  check "git user.name/email" 'git config --global user.name && git config --global user.email' \
                              "git config --global user.name/user.email"
  check "Claude Code login"   'claude_logged_in'                                "claude auth login"
  check "zsh default shell"   '[[ "$(getent passwd "$USER" | cut -d: -f7)" == */zsh ]]' "sudo chsh -s \"\$(command -v zsh)\" \"\$USER\""
  if [[ "$(getent passwd "$USER" | cut -d: -f7)" == */zsh ]] && [[ "${SHELL:-}" != */zsh ]]; then
    printf '  \033[33m!\033[0m zsh becomes active after you log out and back in\n'; fi
  if [[ " $(getent group docker | cut -d: -f4 | tr , ' ') " == *" $USER "* ]]; then
    check "docker group active" '[[ " $(id -nG) " == *" docker "* ]]'              "log out and back in"
  fi
  printf '  \033[33m!\033[0m powerlevel10k needs a Nerd Font (e.g. MesloLGS NF) in your terminal client; `p10k configure` re-runs the wizard\n'
  [[ -d "$BACKUP_DIR" ]] && echo "  Replaced files were backed up to $BACKUP_DIR"
  echo; ((todo == 0)) && echo "All set." || echo "$todo item(s) to finish (see ✗ above)."
}

preflight
github
apt_base
docker_ce
oh_my_zsh
dotfiles
default_shell
node_nvm
uv_tool
claude_code
claude_login
summary
