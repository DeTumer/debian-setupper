# debian-setupper

One script to reproduce my Debian 13 (trixie) dev box: shell, terminal, toolchains and CLIs.

## Usage

```bash
git clone git@github.com:DeTumer/debian-setupper.git
cd debian-setupper
./install.sh
```

Run as your normal user (it calls `sudo` where needed). Re-running is safe.
Skip any step with `SKIP_<STEP>=1`: `APT`, `DOCKER`, `OMZ`, `DOTFILES`, `CHSH`, `NODE`, `UV`, `CLAUDE`, `GIT`.

```bash
SKIP_DOCKER=1 SKIP_CLAUDE=1 ./install.sh
```

## What it sets up

| Area | Details |
|------|---------|
| Shell | zsh as default shell, oh-my-zsh, powerlevel10k (classic / nerdfont-v3 / dark), plugins: `git zsh-autosuggestions zsh-syntax-highlighting command-not-found` |
| Terminal | tmux, nano, less, bash-completion |
| Apt tools | git curl wget unzip zip parted tcpdump net-tools lsof openssh-server python3-venv |
| Toolchains | build-essential (gcc/g++ 14, make), pkgconf, tcc, Go 1.27 (trixie-backports), Ruby + rake, gh |
| Network/security | tshark, suricata + suricata-update (service disabled by default), iodine, dns2tcp |
| Containers | Docker CE + buildx + compose plugin, user added to `docker` group |
| Node | nvm v0.40.3, Node LTS (default), latest npm, corepack shims (pnpm/yarn) in `~/.local/bin` |
| Python | uv in `~/.local/bin` |
| AI | Claude Code + `~/.claude/settings.json` + plugins (superpowers, caveman, frontend-design, context7, skill-creator, github, playwright, chrome-devtools-mcp) |

Dotfiles live in `dotfiles/`: `zshrc`, `p10k.zsh`, `gh-config.yml`, `claude-settings.json`.
Any file it replaces is first copied to `~/.debian-setupper-backup-<timestamp>/`.

## Not included (on purpose)

SSH keys, gh / Claude auth tokens, shell history, git identity. After install:

1. `gh auth login` then `gh auth setup-git`
2. `claude` and log in
3. `git config --global user.name ...` / `user.email ...`
4. Log out and back in (default shell + docker group)
5. Set a Nerd Font (e.g. MesloLGS NF) in your terminal client so the p10k prompt renders; `p10k configure` to re-run the wizard
