#!/usr/bin/env bash
# Optional: install Oh My Pi (omp) on this machine.
# Used inside codespaces if you want OMP available there;
# locally you've already got it from brew/another install path.
set -euo pipefail

if command -v omp >/dev/null 2>&1; then
  printf 'omp already installed: %s\n' "$(omp --version 2>&1 | head -1)"
  if [ -t 0 ]; then
    printf 'Continue to upgrade? [Enter to continue, Ctrl-C to abort] '
    read -r _
  else
    printf 'non-interactive shell — skipping upgrade.\n'
    exit 0
  fi
fi

curl -fsSL https://omp.sh/install | sh

cat <<'EOF'

next:
  1) run 'omp' to launch
  2) pick a model provider on first run
  3) your ~/.omp/agent/config.yml is already symlinked from this repo
EOF
