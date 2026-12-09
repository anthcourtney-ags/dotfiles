#!/usr/bin/env bash
# Idempotent dotfiles installer, split into two phases:
#
#  Phase 1 — FAST (sub-second on a warm filesystem). Symlinks, omp persistence
#    redirect (codespaces), chsh to zsh, ~/.bash_profile wait-gate, git
#    credential helper. These are the bits that decide what shell an SSH
#    session lands in.
#
#  Phase 2 — SLOW (network + apt). Package installs, starship/nvim downloads,
#    zsh-vi-mode clone, tmux plugin manager bootstrap, omp install. On the
#    Codespaces initial postCreate hook (CODESPACES && non-interactive &&
#    /tmp/dotfiles-ready missing) Phase 2 forks into the background so
#    install.sh returns control to devcontainer-cli in under a second — early
#    SSH connections hit the bash_profile wait-gate instead of a bash login
#    with no customisations, and pivot into zsh the moment Phase 2 marks
#    /tmp/dotfiles-ready. On `dotup` re-runs and on macOS, Phase 2 runs
#    inline so the user sees progress.
#
#  REMOVED from Phase 2 (vs. the older single-phase install.sh):
#    - `nvim --headless +Lazy! sync`. lazy.nvim has its own bootstrap stanza
#      in init.lua and installs declared plugins on first interactive launch.
#    - mason LSP pre-install. mason-lspconfig is configured with
#      `ensure_installed` + `automatic_installation = true` on a VeryLazy
#      event, so language servers install on first nvim launch.
#  Together these two used to add 60–90s of headless nvim time to install.sh.
#  First interactive `nvim` is now ~30–60s slower the first time it's opened
#  in a fresh codespace — but install.sh finishes in seconds, which is the
#  trade we want (Codespaces marks the codespace "Available" the moment the
#  container starts; the dotfiles install needs to be done by then, otherwise
#  early SSH hits a half-baked state).

set -euo pipefail

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_DIR="$HOME/.dotfiles-backup-$(date +%Y%m%d-%H%M%S)"
_did_backup=0

is_codespaces()  { [[ -n "${CODESPACES:-}" ]]; }
is_macos()       { [[ "$(uname -s)" = "Darwin" ]]; }
is_linux()       { [[ "$(uname -s)" = "Linux"  ]]; }
is_interactive() { [[ -t 1 ]]; }

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }

link() {
  local src="$DOTFILES/$1" dst="$HOME/$2"
  [[ -e $src ]] || { printf '  skip (missing in repo): %s\n' "$1"; return; }
  mkdir -p "$(dirname "$dst")"
  if [[ -L $dst ]]; then
    rm -f "$dst"
  elif [[ -e $dst ]]; then
    if [[ $_did_backup -eq 0 ]]; then
      mkdir -p "$BACKUP_DIR"
      _did_backup=1
    fi
    mv "$dst" "$BACKUP_DIR/"
    printf '  backed up: %s -> %s/\n' "$dst" "$BACKUP_DIR"
  fi
  ln -sn "$src" "$dst"
  printf '  linked: ~/%s -> %s\n' "$2" "$src"
}

# `chsh` to zsh. Idempotent: bails if /etc/passwd already says zsh. Called
# once in Phase 1 (assumes zsh is on the base image — true for the Codespaces
# universal image) and once at the top of Phase 2 right after `apt install`
# in the rare case the base image lacks zsh.
chsh_to_zsh() {
  local zsh_bin current
  command -v zsh >/dev/null 2>&1 || return 0
  zsh_bin="$(command -v zsh)"
  current="$(getent passwd "$USER" 2>/dev/null | cut -d: -f7)"
  [[ $current = "$zsh_bin" ]] && return 0   # already zsh
  # codespaces' `node` user has passwordless sudo; bare chsh requires a
  # password we don't have. Try sudo first, fall through to bare chsh.
  if   sudo -n chsh -s "$zsh_bin" "$USER" 2>/dev/null \
    || chsh -s "$zsh_bin" 2>/dev/null; then
    log "default shell changed to zsh (next login)"
  else
    log "couldn't chsh — run 'sudo chsh -s $zsh_bin $USER' manually"
  fi
}

# ════════════════════════════════════════════════════════════════════════════
# PHASE 1 — fast. Decides what SSH lands in.
# ════════════════════════════════════════════════════════════════════════════

# ─── Core links (all platforms) ──────────────────────────────────────────────
log "linking shell configs"
link home/.zshrc            .zshrc
link home/.tmux.conf        .tmux.conf
link home/.vimrc            .vimrc
link config/starship.toml   .config/starship.toml
link config/nvim/init.lua   .config/nvim/init.lua
# Codespaces: redirect ~/.omp/agent onto /workspaces (the only mount that
# survives container rebuilds), and let the Mac mirror it bidirectionally to
# every other codespace via ~/.local/bin/omp-sessions-sync. Idempotent —
# repairs wrong/dangling links on every run. No-op outside Codespaces.
if is_codespaces; then
  _omp_store="/workspaces/.omp-agent"
  _omp_link="$HOME/.omp/agent"
  mkdir -p "$_omp_store" "$(dirname "$_omp_link")"
  # Migrate any pre-existing real directory into the persistent store, then
  # remove it so we can put a symlink in its place.
  if [[ -d $_omp_link && ! -L $_omp_link ]]; then
    cp -an "$_omp_link"/. "$_omp_store"/ 2>/dev/null || true
    rm -rf "$_omp_link"
  fi
  # Repair wrong / dangling symlinks.
  if [[ -L $_omp_link && $(readlink "$_omp_link") != "$_omp_store" ]]; then
    rm -f "$_omp_link"
  fi
  [[ -e $_omp_link ]] || ln -s "$_omp_store" "$_omp_link"
  log "omp persistence: ~/.omp/agent -> $_omp_store"
  unset _omp_store _omp_link
fi

link omp/config.yml         .omp/agent/config.yml

# ─── macOS-only links + defaults (all fast) ──────────────────────────────────
if is_macos; then
  log "linking macOS-only configs"
  link config/kitty/kitty.conf         .config/kitty/kitty.conf
  link config/skhd/skhdrc              .config/skhd/skhdrc
  link config/aerospace/aerospace.toml .config/aerospace/aerospace.toml

  log "applying macOS system defaults"
  "$DOTFILES/macos/defaults.sh"

  # omp-sessions-sync: Mac side of the cross-codespace state bridge.
  # Symlinks the script, renders the launchd plist from a template
  # (__HOME__ → $HOME so the agent's hardcoded paths track this Mac),
  # and (re)loads the agent only when the rendered plist differs from
  # what's already installed — keeps `dotup` quiet on no-op runs.
  log "wiring omp-sessions-sync launchd agent"
  link macos/omp-sessions-sync .local/bin/omp-sessions-sync
  _plist_src="$DOTFILES/macos/LaunchAgents/sh.omp.sessions-sync.plist"
  _plist_dst="$HOME/Library/LaunchAgents/sh.omp.sessions-sync.plist"
  _plist_tmp="$(mktemp)"
  sed "s|__HOME__|$HOME|g" "$_plist_src" > "$_plist_tmp"
  mkdir -p "$(dirname "$_plist_dst")"
  if ! cmp -s "$_plist_tmp" "$_plist_dst"; then
    mv "$_plist_tmp" "$_plist_dst"
    # bootout may fail (agent not loaded yet on first install) — ignore.
    launchctl bootout "gui/$(id -u)" "$_plist_dst" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$_plist_dst"
    log "  (re)loaded sh.omp.sessions-sync"
  else
    rm -f "$_plist_tmp"
    log "  sh.omp.sessions-sync plist unchanged"
  fi
  unset _plist_src _plist_dst _plist_tmp
fi

# ─── Linux: chsh, bash_profile wait-gate, git credential helper ──────────────
# Sub-second on every codespaces image we've shipped against. Done BEFORE
# Phase 2 so any SSH that lands mid-bootstrap sees a zsh login shell and the
# wait-gate, not a bare bash login.
if is_linux; then
  chsh_to_zsh

  # belt-and-suspenders: even if chsh worked, sshd-spawned shells can land in
  # bash when /etc/passwd hasn't been re-read (and on some images chsh just
  # silently no-ops). Append a wait-then-pivot block to ~/.bash_profile so
  # interactive bash logins:
  #   1) block until install.sh's Phase 2 signals ready via /tmp/dotfiles-
  #      ready, so sshing in mid-bootstrap doesn't dump you into prompt-less
  #      bash before zsh/starship/nvim are installed — bounded 5min so a
  #      failed Phase 2 can't lock you out forever;
  #   2) exec zsh -l once the touchfile is up.
  # Sentinel marker keeps appends idempotent across `dotup` runs.
  BP="$HOME/.bash_profile"
  MARK="# dotfiles: wait-then-pivot to zsh"
  # Migrate the old one-line pivot (from before the bounded-wait gate) if it's
  # the only thing in place. Strip the marker line + the case statement that
  # immediately follows it. Idempotent: no-op once the new block has been
  # appended.
  if [[ -f $BP ]] && grep -qF "# dotfiles: pivot to zsh" "$BP" && ! grep -qF "$MARK" "$BP"; then
    # sed -i has different in-place semantics on BSD vs GNU; -i.bak works on both.
    sed -i.bak -e '/^# dotfiles: pivot to zsh$/,+1d' "$BP"
    rm -f "$BP.bak"
    log "migrated old single-line zsh pivot out of ~/.bash_profile"
  fi
  if [[ ! -f $BP ]] || ! grep -qF "$MARK" "$BP"; then
    cat >> "$BP" <<'EOF'

# dotfiles: wait-then-pivot to zsh
case $- in *i*)
  if [ -n "${CODESPACES:-}" ] && [ ! -f /tmp/dotfiles-ready ]; then
    printf '\033[1;33m⏳ Codespaces dotfiles bootstrap still running — waiting (up to 5min)...\033[0m\n'
    for _ in $(seq 1 300); do
      [ -f /tmp/dotfiles-ready ] && break
      sleep 1
    done
    if [ -f /tmp/dotfiles-ready ]; then
      printf '\033[1;32m✓ Ready.\033[0m\n'
    else
      printf '\033[1;31m⚠ Bootstrap did not complete in 5min — falling through to bash.\033[0m\n'
    fi
  fi
  command -v zsh >/dev/null 2>&1 && exec zsh -l
;; esac
EOF
    log "appended wait-then-pivot to ~/.bash_profile"
  fi

  # in a codespace, the dotfiles repo is cloned anonymously, so `dotup` -> git
  # pull would fail on a private repo. codespaces injects $GITHUB_TOKEN into
  # the integrated VS Code terminal — but NOT into sshd-spawned shells. The
  # token is also persisted to /workspaces/.codespaces/shared/.env, so the
  # helper sources that as a fallback. Works in both contexts; tracks token
  # rotations because the file is re-read every git operation.
  if is_codespaces; then
    git config --global --replace-all credential.helper \
      '!f() {
         if [ -z "${GITHUB_TOKEN:-}" ] && [ -r /workspaces/.codespaces/shared/.env ]; then
           . /workspaces/.codespaces/shared/.env
         fi
         test -n "${GITHUB_TOKEN:-}" && printf "username=x-access-token\npassword=%s\n" "$GITHUB_TOKEN"
       }; f'
    log "wired git credential.helper for codespaces (\$GITHUB_TOKEN + shared/.env fallback)"
  fi
fi

# ════════════════════════════════════════════════════════════════════════════
# PHASE 2 — slow. Forked to background on Codespaces postCreate.
# ════════════════════════════════════════════════════════════════════════════

_dotfiles_phase2() {
  # ─── Linux / Codespaces: install portable deps ─────────────────────────────
  if is_linux; then
    if [[ -r $DOTFILES/codespaces/apt-packages.txt ]]; then
      PKGS=$(grep -v '^[[:space:]]*\(#\|$\)' "$DOTFILES/codespaces/apt-packages.txt" | xargs)
      if [[ -n $PKGS ]]; then
        log "installing apt packages: $PKGS"
        sudo apt-get update -qq
        sudo apt-get install -y -qq $PKGS
      fi
    fi

    # Retry chsh in case the base image lacked zsh and apt has now provided it.
    # No-op if Phase 1's chsh already succeeded.
    chsh_to_zsh

    # zsh-vi-mode isn't packaged in apt — clone if missing
    ZVM_DIR="$HOME/.zsh/plugins/zsh-vi-mode"
    if [[ ! -d $ZVM_DIR ]]; then
      log "cloning zsh-vi-mode"
      mkdir -p "$(dirname "$ZVM_DIR")"
      git clone --depth=1 https://github.com/jeffreytse/zsh-vi-mode "$ZVM_DIR"
    fi

    # starship isn't in apt either — install via official script if missing
    if ! command -v starship >/dev/null 2>&1; then
      log "installing starship"
      curl -fsSL https://starship.rs/install.sh | sh -s -- -y >/dev/null
    fi

    # neovim — apt's nvim on Debian trixie lags multiple minor versions behind
    # what current telescope.nvim + nvim-treesitter expect. Pull the `stable`
    # tarball from neovim/neovim releases (auto-tracks new minor releases).
    # /usr/local/bin precedes /usr/bin in $PATH so this shadows any apt nvim.
    if ! command -v nvim >/dev/null 2>&1; then
      log "installing neovim (stable tarball -> /opt/nvim)"
      curl -fsSL -o /tmp/nvim.tar.gz \
        https://github.com/neovim/neovim/releases/download/stable/nvim-linux-x86_64.tar.gz
      sudo rm -rf /opt/nvim /opt/nvim-linux-x86_64
      sudo tar -C /opt -xzf /tmp/nvim.tar.gz
      sudo mv /opt/nvim-linux-x86_64 /opt/nvim
      sudo ln -sf /opt/nvim/bin/nvim /usr/local/bin/nvim
      rm -f /tmp/nvim.tar.gz
    fi

    # Go — required for mason to install gopls. aigentsphere_fuse's
    # scripts/container/post-create.sh installs go1.22.4 to /usr/local/go,
    # but a dotfiles-only codespace (or any non-fuse repo) gets nothing —
    # Debian's golang-go on bookworm is 1.19, too stale for current gopls.
    # Pull the latest stable Go tarball to /usr/local/go (same location fuse
    # uses). If fuse's post-create runs later it'll `rm -rf /usr/local/go`
    # and extract its pinned 1.22.4 on top — fuse's pin still wins.
    # Literal-path check is needed because /usr/local/go/bin isn't on the
    # default bash $PATH (.zshrc adds it for interactive shells).
    if ! command -v go >/dev/null 2>&1 && [[ ! -x /usr/local/go/bin/go ]]; then
      GO_ARCH=
      case "$(uname -m)" in
        x86_64|amd64)  GO_ARCH=amd64 ;;
        aarch64|arm64) GO_ARCH=arm64 ;;
      esac
      if [[ -n $GO_ARCH ]]; then
        log "installing go (latest stable tarball -> /usr/local/go)"
        GO_VERSION="$(curl -fsSL "https://go.dev/VERSION?m=text")"
        GO_VERSION="${GO_VERSION%%$'\n'*}"
        curl -fsSL -o /tmp/go.tar.gz \
          "https://go.dev/dl/${GO_VERSION}.linux-${GO_ARCH}.tar.gz"
        sudo rm -rf /usr/local/go
        sudo tar -C /usr/local -xzf /tmp/go.tar.gz
        rm -f /tmp/go.tar.gz
      else
        log "unknown arch $(uname -m); skipping go install"
      fi
    fi

    # fd-find ships as `fdfind` on Debian; telescope's find_files auto-detects
    # `fd`. Symlink so it picks up the faster path.
    if command -v fdfind >/dev/null 2>&1 && ! command -v fd >/dev/null 2>&1; then
      sudo ln -sf "$(command -v fdfind)" /usr/local/bin/fd
    fi

    # omp — auto-install on Linux (it's harmless to re-run; install-omp.sh
    # short-circuits in non-interactive shells when omp is already present).
    if [[ -x $DOTFILES/install-omp.sh ]]; then
      log "ensuring omp is installed"
      "$DOTFILES/install-omp.sh" </dev/null || log "omp install failed (continuing)"
    fi
  fi

  # ─── macOS: OMP Desktop (apoc/omp-desktop) ─────────────────────────────────
  # Native Tauri GUI for omp: one tab per `omp --mode rpc-ui` process, project
  # sidebar, subagent swimlane, browser panel, git browser. Not in any brew
  # cask (yet), so pin a GitHub release, download the aarch64 DMG, copy to
  # /Applications, clear quarantine (ad-hoc signed, so first launch would
  # otherwise hit the "could not verify" dialog). Idempotent: skips if the
  # installed version already matches OMPD_VERSION.
  if is_macos; then
    OMPD_VERSION="0.16.1"
    OMPD_APP="/Applications/OMP Desktop.app"
    OMPD_INSTALLED=""
    if [[ -d $OMPD_APP ]]; then
      OMPD_INSTALLED=$(/usr/libexec/PlistBuddy \
        -c 'Print CFBundleShortVersionString' \
        "$OMPD_APP/Contents/Info.plist" 2>/dev/null || true)
    fi
    if [[ $OMPD_INSTALLED != "$OMPD_VERSION" ]]; then
      ARCH=$(uname -m)   # arm64 on Apple Silicon, x86_64 on Intel
      case "$ARCH" in
        arm64)  OMPD_ASSET="aarch64" ;;
        x86_64) OMPD_ASSET="x64"     ;;
        *)      OMPD_ASSET="" ;;
      esac
      if [[ -n $OMPD_ASSET ]]; then
        log "installing OMP Desktop $OMPD_VERSION (was: ${OMPD_INSTALLED:-none})"
        OMPD_DMG=/tmp/omp-desktop-$OMPD_VERSION.dmg
        OMPD_URL="https://github.com/apoc/omp-desktop/releases/download/v${OMPD_VERSION}/OMP.Desktop_${OMPD_VERSION}_${OMPD_ASSET}.dmg"
        curl -fsSL -o "$OMPD_DMG" "$OMPD_URL"
        OMPD_MOUNT=$(hdiutil attach -nobrowse "$OMPD_DMG" | grep -oE '/Volumes/.*' | head -1)
        if [[ -n $OMPD_MOUNT ]]; then
          rm -rf "$OMPD_APP"
          cp -R "$OMPD_MOUNT/OMP Desktop.app" /Applications/
          hdiutil detach -quiet "$OMPD_MOUNT"
          # Ad-hoc signed only; strip quarantine so Gatekeeper doesn't block
          # first launch. App's own minisign key still verifies updates.
          xattr -dr com.apple.quarantine "$OMPD_APP" 2>/dev/null || true
        else
          log "OMP Desktop: mount failed, skipping"
        fi
        rm -f "$OMPD_DMG"
      else
        log "OMP Desktop: unknown macOS arch $ARCH, skipping"
      fi
    fi
  fi

  # ─── tmux plugin manager (tpm) + declared @plugin lines ────────────────────
  # Both platforms. On Linux this MUST run after the apt block above (tmux is
  # installed there). On macOS tmux comes from brew so it's already on PATH.
  TPM_DIR="$HOME/.tmux/plugins/tpm"
  if [[ ! -d $TPM_DIR ]]; then
    log "cloning tmux plugin manager (tpm)"
    git clone --depth=1 https://github.com/tmux-plugins/tpm "$TPM_DIR"
  fi

  # tpm's install_plugins needs a live tmux server that's already sourced the
  # conf, so $TMUX_PLUGIN_MANAGER_PATH is set. Use a private socket so we don't
  # touch any running tmux session.
  if command -v tmux >/dev/null 2>&1 && [[ -x $TPM_DIR/bin/install_plugins ]]; then
    log "bootstrapping tmux plugins via private tmux socket"
    TPM_SOCK="_dot_tpm_$$"
    tmux -L "$TPM_SOCK" -f "$HOME/.tmux.conf" new-session -d -s _bootstrap 2>/dev/null || true
    if tmux -L "$TPM_SOCK" has-session 2>/dev/null; then
      if ! tmux -L "$TPM_SOCK" run-shell "$TPM_DIR/bin/install_plugins" 2>/dev/null; then
        log "tpm install_plugins reported errors — hit 'prefix + I' inside tmux to retry"
      fi
      tmux -L "$TPM_SOCK" kill-server 2>/dev/null || true
    else
      log "couldn't start temp tmux server; hit 'prefix + I' inside tmux to install"
    fi
  fi

  # Ready marker. Last command in Phase 2 — only created when every step
  # above succeeded (set -e exits on failure). Path is /tmp so it's wiped
  # on Rebuild Container (forcing the wait-gate to re-arm) but survives
  # Stop/Start (no false stall on resume).
  if is_codespaces; then
    touch /tmp/dotfiles-ready
  fi
}

# Codespaces postCreate (non-interactive + no prior ready marker): fork Phase
# 2 in the background so install.sh returns to devcontainer-cli immediately.
# Early SSH connections hit the bash_profile wait-gate written in Phase 1.
# `dotup` (interactive) and macOS run Phase 2 inline so the user sees output.
_BACKGROUNDED=0
if is_codespaces && ! is_interactive && [[ ! -f /tmp/dotfiles-ready ]]; then
  PHASE2_LOG=/tmp/dotfiles-bootstrap.log
  log "phase 1 done. backgrounding phase 2 (logs: $PHASE2_LOG)"
  _BACKGROUNDED=1
  (
    set -euo pipefail
    printf '===== dotfiles phase 2 starting %s =====\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    _dotfiles_phase2
    printf '===== dotfiles phase 2 done %s =====\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  ) >>"$PHASE2_LOG" 2>&1 </dev/null &
  disown
else
  _dotfiles_phase2
fi

if [[ $_did_backup -eq 1 ]]; then
  log "previous files backed up to: $BACKUP_DIR"
fi

if (( _BACKGROUNDED )); then
  log "phase 2 will signal completion at /tmp/dotfiles-ready"
else
  log "done. open a new shell (or 'exec zsh') to apply."
fi
