#!/bin/bash
# Removes the ArcSidebar tweak. Pass --all to remove DiaTweaks too and get stock Dia back.
set -euo pipefail
SUPPORT="$HOME/Library/Application Support/DiaPatches"
osascript -e 'quit app "Dia"' >/dev/null 2>&1 || true
for _ in $(seq 1 20); do pgrep -xq Dia || break; sleep 0.5; done
if [ "${1:-}" = "--all" ]; then
  "$SUPPORT/bin/diapatch" uninstall --purge
else
  rm -rf "$SUPPORT/local/ArcSidebar"
  defaults write com.diapatches arcSidebar -bool NO; defaults write com.diapatches arcPeekButtons -bool NO
  "$SUPPORT/bin/diapatch" local build
fi
open -a Dia
