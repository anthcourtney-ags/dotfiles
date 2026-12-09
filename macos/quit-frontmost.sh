#!/bin/sh
# Quit the frontmost macOS application.
# Used by AeroSpace's Option+D binding (see config/aerospace/aerospace.toml).
#
# Why this and not osascript inline in the TOML?
#   - Escaping nested quotes in TOML is fragile.
#   - macOS automation permissions are per-binary. A stable script path means
#     the user grants the permission once and it sticks.
#
# Why "path to frontmost application" and not "tell System Events"?
#   - System Events requires a separate Automation permission grant. Standard
#     Additions ('path to frontmost application') is built-in and only needs
#     per-target-app Automation permission — which macOS prompts cleanly for.

set -eu
log=/tmp/quit-frontmost.log

front=$(/usr/bin/osascript -e 'POSIX path of (path to frontmost application as text)' 2>>"$log") || {
  echo "$(date +%FT%T) failed: could not get frontmost app" >>"$log"
  exit 1
}

echo "$(date +%FT%T) quitting: $front" >>"$log"

/usr/bin/osascript -e "tell application \"$front\" to quit" 2>>"$log"
