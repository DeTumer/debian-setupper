# debian-setupper

Personal dev-box setup: one idempotent installer for Debian 13 (trixie) that also adapts to other Debian/Ubuntu releases.

## Layout
- `install.sh`: main installer. Steps run in order (`preflight github apt_base docker_ce oh_my_zsh dotfiles default_shell node_nvm uv_tool claude_code claude_login summary`); each can be skipped with `SKIP_<STEP>=1`.
- `bootstrap.sh`: GitHub SSH key + gh device-flow login + git identity, then clone and run `install.sh`. `--github-only` stops after GitHub.
- `dotfiles/`: `zshrc`, `p10k.zsh`, `gh-config.yml`, `claude-settings.json` (copied to `~/.claude/settings.json`).
- `scripts/sync-readme.sh`: copies `bootstrap.sh` into the README paste block.

## Rules
- **After editing `bootstrap.sh`, run `scripts/sync-readme.sh`** (`--check` only verifies). Never edit the README block by hand.
- `bootstrap.sh` is pasted into an interactive shell: no tabs, and no `!` followed by a non-space (history expansion).
- Everything must stay idempotent: check before acting, safe to re-run.
- Adapt, don't fail: skip packages a release lacks (`available`), branch on `$OS_ID` / `$OS_CODENAME`, never add Debian repos on Ubuntu.
- Run as the normal user; use `sudo` per command. Back up files before replacing them (`install_file`).
- Never commit secrets: SSH keys, gh/Claude tokens, shell history.
- The installer sets up Claude Code and its settings only: no plugins, skills, marketplaces or status line (those are managed per box).

## Verify
- `bash -n install.sh bootstrap.sh` and `shellcheck` (if installed) on changed scripts.
- `scripts/sync-readme.sh --check`.
- Real test target: a fresh Debian 13 or Ubuntu VM; the current box is Ubuntu on Oracle Cloud.
