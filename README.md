# dotfiles

Personal config — zsh, tmux, vim, kitty, starship, oh-my-pi — git-tracked and
symlink-deployed. Works on macOS (daily-driver laptop) and Linux (GitHub
Codespaces).

## Install

```bash
git clone git@github.com:scott-simmons-aigentsphere/dotfiles.git ~/dotfiles
cd ~/dotfiles && ./install.sh
```

`install.sh` is idempotent: re-run it any time. Pre-existing real files (not
symlinks) get moved into `~/.dotfiles-backup-<timestamp>/` before linking, so
nothing is destroyed.

### macOS prereqs

Brew formulae aren't bundled into this repo — install them yourself. The
nvim config needs two:

```bash
brew install neovim node
```

`neovim` runs the editor; `node` lets mason.nvim install the 10 npm-packaged
LSP servers (TypeScript, ESLint, Tailwind, YAML, JSON, Bash, Docker, Prisma,
Pyright, CSS) on first nvim launch. Without `node`, mason installs only the
3 native-binary LSPs (terraform-ls, lua-language-server, marksman); re-open
nvim after `brew install node` to pick up the rest.

Linux/Codespaces gets `nodejs` + `npm` via `codespaces/apt-packages.txt` — no
manual step.

## Codespaces

Point [github.com/settings/codespaces](https://github.com/settings/codespaces)
at this repo. Every new codespace auto-clones it and runs `install.sh`.

**Dotfiles run on codespace CREATE only** — not on stop/start, not on rebuild.
If you edit the repo and want the change in an existing codespace, run:

```bash
dotup    # alias in .zshrc: cd ~/dotfiles && git pull --ff-only && ./install.sh
```

### Creating a codespace

`cscreate` (defined in `.zshrc`) wraps `gh codespace create` with the repo
defaulted to `$CS_DEFAULT_REPO` (currently `aigentsphere/aigentsphere_fuse`)
and `--default-permissions` so the "authorize additional permissions?" prompt
stops showing up after the first one-time UI approval.

```bash
cscreate                                  # default repo, prompts for branch/machine
cscreate -b main -m basicLinux32gb        # branch + machine, fully unattended
cscreate -R other/repo -b feature/x       # different repo
```

The repo's `devcontainer.json` must include the sshd feature for `gh codespace
ssh` (and `cssh` below) to work:

```json
"features": {
  "ghcr.io/devcontainers/features/sshd:1": {}
}
```

### SSH from a local kitty terminal

`cssh` (defined in `.zshrc`) wraps `gh codespace ssh` for the common case:

```bash
cssh                     # ssh into the first listed codespace
cssh <name>              # ssh into a named codespace
cssh <name> tmux new -As d   # ssh in and exec a command (with TTY)
gh codespace list        # see names
```

Two things `install.sh` does to make this experience match the local one:

- **`kitty-terminfo` is apt-installed.** Local kitty advertises
  `TERM=xterm-kitty` over SSH. Without the entry on the remote, tmux exits
  immediately and ncurses redraws come out as garbage (powerline glyphs
  rendering as `t t x u` etc.). With it, tmux/nvim/anything ncurses behaves.
- **Default shell → zsh, with a wait-gated bash fallback.** `chsh -s $(command
  -v zsh)` runs via passwordless sudo in install.sh's Phase 1. Belt-and-
  suspenders: `~/.bash_profile` gets a wait-then-pivot block — interactive
  bash logins block (up to 5min) on `/tmp/dotfiles-ready` before `exec zsh
  -l`, so SSH'ing in mid-bootstrap won't dump you into a half-installed bash
  shell.

### OMP inside a codespace

Auto-installed on Linux — `install.sh` runs `install-omp.sh` after the apt
block, which fetches the upstream binary (`curl -fsSL https://omp.sh/install
| sh`) and drops it at `~/.local/bin/omp`. Idempotent: skips the upgrade
prompt in non-interactive shells (so `dotup` doesn't hang), re-installs
cleanly on a fresh codespace.

`omp/config.yml` is already symlinked to `~/.omp/agent/config.yml` by the
core link step, so config lands in the same step as the binary.

## Layout

```
home/                          → $HOME/
  .zshrc                       → ~/.zshrc
  .tmux.conf                   → ~/.tmux.conf
  .vimrc                       → ~/.vimrc
config/                        → $HOME/.config/
  starship.toml                → ~/.config/starship.toml
  kitty/kitty.conf             → ~/.config/kitty/kitty.conf       (macOS only)
  skhd/skhdrc                  → ~/.config/skhd/skhdrc            (macOS only)
  aerospace/aerospace.toml     → ~/.config/aerospace/aerospace.toml (macOS only)
omp/                           → $HOME/.omp/agent/
  config.yml                   → ~/.omp/agent/config.yml
macos/defaults.sh              system-level defaults (Spotlight hotkey, etc.); install.sh runs it on macOS
codespaces/apt-packages.txt    portable deps installed on Linux by install.sh
install.sh                     symlinks + Linux deps. Run this.
install-omp.sh                 optional: install omp in a codespace.
```

## Editing

The repo IS the source of truth. Because everything is symlinked, editing
`~/.zshrc` actually edits `~/dotfiles/home/.zshrc`. Commit + push from
`~/dotfiles` like any repo.

## What is NOT tracked

- `~/.omp/agent/` databases, sessions, logs — runtime state, not config. Only
  `config.yml` is tracked.
- Brew formulae / system packages — out of scope; only plain-text dot-configs.
- Kitty config on Linux — kitty is a local terminal emulator, codespaces never
  see it. `install.sh` skips the link on Linux.

## Portability of `.zshrc`

Plugin paths differ between macOS (`/opt/homebrew/...`) and Debian/Ubuntu
(`/usr/share/...`). The zshrc uses a `_dot_source_first` helper that walks a
candidate list and sources the first hit, so the same file works on both.

`zsh-vi-mode` isn't packaged in apt — `install.sh` git-clones it to
`~/.zsh/plugins/zsh-vi-mode/` on Linux, which the helper picks up.
