#!/bin/bash
# Arc-style Dia: installs DiaTweaks, adds the ArcSidebar local tweak and turns on the Arc-like settings.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SUPPORT="$HOME/Library/Application Support/DiaPatches"
DIAPATCH="$SUPPORT/bin/diapatch"

[ -d /Applications/Dia.app ] || { echo "Install Dia first: https://www.diabrowser.com" >&2; exit 1; }

if [ ! -x "$DIAPATCH" ]; then
  echo "==> Installing DiaTweaks (github.com/JaceThings/DiaTweaks)"
  if [ -d "$HOME/DiaTweaks/.git" ]; then git -C "$HOME/DiaTweaks" pull --ff-only; else git clone --depth 1 https://github.com/JaceThings/DiaTweaks.git "$HOME/DiaTweaks"; fi
  osascript -e 'quit app "Dia"' >/dev/null 2>&1 || true
  sleep 2
  "$HOME/DiaTweaks/install.sh" -y
fi

echo "==> Adding the ArcSidebar tweak"
mkdir -p "$SUPPORT/local/ArcSidebar"
cp "$HERE"/ArcSidebar/*.m "$SUPPORT/local/ArcSidebar/"

echo "==> Turning on the Arc-like settings"
on()  { for k in "$@"; do defaults write com.diapatches "$k" -bool YES; done; }
off() { for k in "$@"; do defaults write com.diapatches "$k" -bool NO; done; }
on  localTweaks arcSidebar arcPeekButtons hideToolbar \
    commandBar commandBarHideTab commandBarShadow commandBarInteractive \
    hidePinnedTabBorder hidePinnedTabCard hideTabGroupBackground \
    pinnedTabCloseButton pinnedTabMinusButton
off revealToolbarOnHover commandBarBlur commandBarDarken

echo "==> Building"
osascript -e 'quit app "Dia"' >/dev/null 2>&1 || true
for _ in $(seq 1 20); do pgrep -xq Dia || break; sleep 0.5; done
"$DIAPATCH" local build
open -a Dia
echo "Done. Dia should now look like Arc."
