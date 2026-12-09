#!/usr/bin/env bash
# macOS system-level defaults — not dot-config files, but settings worth
# tracking so a fresh Mac comes up the way you like it.
#
# Idempotent: re-run any time. Skips silently on non-macOS.
# Invoked by install.sh on macOS, or run directly: ./macos/defaults.sh

set -euo pipefail

[[ "$(uname -s)" = "Darwin" ]] || { echo "macos/defaults.sh: not macOS, skipping"; exit 0; }

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }

# ─── Spotlight: Cmd+Space -> Option+Space ────────────────────────────────────
# Reference: AppleSymbolicHotKey IDs
#   64 = "Show Spotlight search"
# parameters array = [character, keyCode, modifierMask]
#   character    32       = ASCII space
#   keyCode      49       = kVK_Space
#   modifierMask 524288   = NSEventModifierFlagOption (Option/Alt only)
#   (other masks: shift=131072, control=262144, command=1048576)
log "Spotlight shortcut -> Option+Space"
defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 64 \
  "<dict>
     <key>enabled</key><true/>
     <key>value</key>
     <dict>
       <key>type</key><string>standard</string>
       <key>parameters</key>
       <array>
         <integer>32</integer>
         <integer>49</integer>
         <integer>524288</integer>
       </array>
     </dict>
   </dict>"

# Reload the symbolic-hotkey daemon so the change applies without logout
/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u

log "done"
