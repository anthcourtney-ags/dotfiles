# ─── helpers ─────────────────────────────────────────────────────────────────
# source the first existing path; silently no-op if none found
_dot_source_first() {
  local f
  for f in "$@"; do
    [[ -r $f ]] && { source "$f"; return 0; }
  done
  return 1
}

# ─── history ─────────────────────────────────────────────────────────────────
# extended history (`: <epoch>:<duration>;<cmd>` per entry) makes cross-machine
# merges chronologically meaningful — see csync() below. existing plain-format
# entries keep working; new ones get the timestamp prefix.
HISTFILE=~/.zsh_history
HISTSIZE=100000
SAVEHIST=100000
setopt EXTENDED_HISTORY        # write `: <epoch>:<duration>;<cmd>` per entry
setopt INC_APPEND_HISTORY      # append on each command, not on shell exit
setopt SHARE_HISTORY           # live-merge between concurrent shells
setopt HIST_IGNORE_DUPS        # drop if identical to the last command
setopt HIST_IGNORE_SPACE       # drop leading-space commands (one-off secrets)
setopt HIST_VERIFY             # `!!`/`!$` expand into the prompt, don't auto-run

# ─── PATH ────────────────────────────────────────────────────────────────────
# typeset -U dedupes the `path` array (mirrored to $PATH) so re-sourcing .zshrc
# via `dotup` doesn't grow PATH on every run. Nonexistent entries are kept in
# the array but command lookup silently skips them — safe on Mac (no
# /usr/local/go) and inside any container where post-create hasn't run yet.
#
# Why these entries:
#   /usr/local/go/bin — aigentsphere_fuse's scripts/container/post-create.sh
#     wgets the Go tarball there but only appends to ~/.bashrc; zsh shells
#     (what we use) wouldn't see `go` otherwise, and mason's gopls install
#     would fail with "command not found".
#   $HOME/go/bin      — GOPATH/bin; `go install` (incl. mason's gopls install)
#     drops binaries here.
typeset -U path
path+=(/usr/local/go/bin "$HOME/go/bin")

# ─── zsh-vi-mode plugin ──────────────────────────────────────────────────────
export KEYTIMEOUT=1
ZVM_VI_INSERT_ESCAPE_BINDKEY=jk   # type "jk" to leave insert mode
ZVM_LINE_INIT_MODE=$ZVM_MODE_INSERT
_dot_source_first \
  /opt/homebrew/opt/zsh-vi-mode/share/zsh-vi-mode/zsh-vi-mode.plugin.zsh \
  /usr/share/zsh-vi-mode/zsh-vi-mode.plugin.zsh \
  "$HOME/.zsh/plugins/zsh-vi-mode/zsh-vi-mode.plugin.zsh"

# zsh-vi-mode overrides bindings on init; re-add the emacs keys we want in insert mode
function zvm_after_init() {
  bindkey '^R' history-incremental-search-backward
  bindkey '^S' history-incremental-search-forward
  bindkey '^A' beginning-of-line
  bindkey '^E' end-of-line
  bindkey '^K' kill-line
  bindkey '^U' backward-kill-line
  bindkey '^W' backward-kill-word
  bindkey '^P' up-line-or-history
  bindkey '^N' down-line-or-history
}

# ─── zsh-autosuggestions ─────────────────────────────────────────────────────
# ghost text from history; → or End accepts, Ctrl-Space accepts one word
_dot_source_first \
  /opt/homebrew/share/zsh-autosuggestions/zsh-autosuggestions.zsh \
  /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh \
  /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh \
  "$HOME/.zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh"
bindkey '^ ' forward-word   # Ctrl-Space: accept next word of suggestion

# ─── starship prompt ─────────────────────────────────────────────────────────
command -v starship >/dev/null 2>&1 && eval "$(starship init zsh)"

# ─── zsh-syntax-highlighting (MUST be sourced last) ──────────────────────────
# commands on PATH go green, unknown go red
_dot_source_first \
  /opt/homebrew/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh \
  /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh \
  /usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh \
  "$HOME/.zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"

# ─── tool aliases ────────────────────────────────────────────────────────────
# Debian's fd-find package installs the binary as `fdfind` to avoid clashing
# with an older utility; alias to `fd` only if no real fd is on PATH.
(( $+commands[fdfind] )) && (( ! $+commands[fd] )) && alias fd=fdfind

# ─── dotfiles maintenance ────────────────────────────────────────────────────
# dotfiles only auto-apply on codespace CREATE, not on stop/start. inside a
# long-lived codespace, run `dotup` after pushing changes upstream.
#
# repo path differs by environment:
#   mac:        ~/dotfiles/
#   codespaces: /workspaces/.codespaces/.persistedshare/dotfiles/
# so we resolve the actual location via the .zshrc symlink (${:A} = resolve
# absolute path through symlinks; :h:h strips /home/.zshrc to land at the root).
dotup() {
  local f="$HOME/.zshrc"
  (cd "${f:A:h:h}" && git pull --ff-only && ./install.sh)
}

# ─── codespace create ────────────────────────────────────────────────────────
# `gh codespace create` defaulted to the repo you actually use. Override
# repo/branch/machine with the usual gh flags; everything passes through.
#
# --default-permissions: skip the "authorize additional permissions?" prompt,
# keeping whatever scopes you've previously approved (or the baseline if
# none). The repo's devcontainer can declare extra scopes for $GITHUB_TOKEN;
# you only need to authorize once via the GitHub UI, then this flag is
# how every subsequent create stays unattended.
#
# Usage:
#   cscreate                                # default repo, prompts for branch+machine
#   cscreate -b chore/devcontainer-sshd     # specific branch
#   cscreate -b main -m basicLinux32gb      # branch + machine, no prompts
#   cscreate -R other/repo                  # override the default repo
: ${CS_DEFAULT_REPO:=aigentsphere/aigentsphere_fuse}
cscreate() {
  local -a args=(--default-permissions)
  # only inject -R if the caller didn't override it
  local has_repo=0 a
  for a in "$@"; do
    [[ $a == -R || $a == --repo ]] && { has_repo=1; break }
  done
  (( has_repo )) || args+=(-R "$CS_DEFAULT_REPO")
  gh codespace create "${args[@]}" "$@"
}

# ─── codespace ssh ───────────────────────────────────────────────────────────
# `gh codespace ssh` with conveniences:
#   - no arg: jump into the first listed codespace (matches `csync` UX)
#   - extra args: passed through as the remote command, with a TTY allocated
#     so tmux/nvim render correctly
#
# Requires kitty-terminfo on the remote (installed by ./install.sh) so the
# TERM=xterm-kitty session has cursor/key sequences ncurses can resolve —
# without it tmux exits immediately on the remote.
#
# Usage:
#   cssh                       # ssh into the first codespace
#   cssh <name>                # ssh into a named codespace
#   cssh <name> tmux new -As d # ssh in and run a command
cssh() {
  local name="${1:-$(gh codespace list --json name -q '.[0].name' 2>/dev/null)}"
  if [[ -z $name ]]; then
    print -u2 "cssh: no codespaces available"
    return 1
  fi
  shift 2>/dev/null || true
  if (( $# )); then
    gh codespace ssh -c "$name" -- -t "$*"
  else
    gh codespace ssh -c "$name"
  fi
}

# ─── codespace history sync ──────────────────────────────────────────────────
# Pull a codespace's ~/.zsh_history into local history via `gh cs cp` (scp
# through gh's tunnel — no ssh-config setup needed). Merge is awk set-union:
# every unseen line is appended; existing local lines are preserved verbatim.
# Backup at $HISTFILE.bak before the swap. With EXTENDED_HISTORY on both ends
# new entries carry timestamps, so Ctrl-R sees a coherent timeline.
#
# Usage:
#   csync           # pulls from the first available codespace
#   csync <name>    # explicit codespace name
csync() {
  local name="${1:-$(gh codespace list --json name -q '.[0].name' 2>/dev/null)}"
  if [[ -z $name ]]; then
    print -u2 "csync: no codespaces available"
    return 1
  fi

  local tmp merged
  tmp=$(mktemp)    || return 1
  merged=$(mktemp) || { rm -f "$tmp"; return 1; }

  # `-e` enables tilde/glob expansion on the remote side; without it scp
  # interprets `.zsh_history` literally and fails to resolve relative to $HOME.
  if ! gh codespace cp -e -c "$name" 'remote:~/.zsh_history' "$tmp"; then
    rm -f "$tmp" "$merged"
    return 1
  fi

  touch "$HISTFILE"
  local before=$(wc -l < "$HISTFILE")
  # Preserve $HISTFILE verbatim; append lines from $tmp not already present.
  # Asymmetric on purpose — collapsing pre-existing local duplicates would be
  # a surprising side-effect of running csync.
  awk 'NR==FNR { seen[$0]=1; print; next } !($0 in seen)' \
    "$HISTFILE" "$tmp" > "$merged"

  cp "$HISTFILE" "${HISTFILE}.bak"
  mv "$merged" "$HISTFILE"
  rm -f "$tmp"
  fc -R "$HISTFILE"   # re-read into the running shell so Ctrl-R sees new entries

  local after=$(wc -l < "$HISTFILE")
  printf 'csync: %d total (+%d from %s, backup at %s.bak)\n' \
    "$after" "$((after - before))" "$name" "$HISTFILE"
}

# aws sso login opens the browser via Python's webbrowser module, which on
# macOS defaults to the system default browser. `aws sso ...` always via
# Chrome — BROWSER with %s is parsed by Python's webbrowser and `open -a
# "Google Chrome" <url>` opens that URL in Chrome regardless of system default.
aws() {
  if [[ "$1" == "sso" ]]; then
    BROWSER='open -a "Google Chrome" %s' command aws "$@"
  else
    command aws "$@"
  fi
}

# Run omp inside a persistent tmux session named "omp" so /fork pane|tab have
# a multiplexer to spawn into. `new -A` creates the session or attaches to it,
# so subsequent `omp` invocations reattach to the same tmux. Inside tmux
# already: run omp directly. On detach (prefix+d), you return to this shell.
omp() {
  if [[ -z "$TMUX" ]]; then
    local cmd="command omp"
    local arg
    for arg in "$@"; do
      cmd+=" ${(q)arg}"
    done
    tmux new-session -A -s omp "$cmd"
  else
    command omp "$@"
  fi
}
