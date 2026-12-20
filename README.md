# arc-dia

Make [Dia](https://www.diabrowser.com) look and feel like Arc on macOS. It builds on [DiaTweaks](https://github.com/JaceThings/DiaTweaks) and adds one tweak of its own, ArcSidebar.

## What you get

- **No top toolbar.** Pages fill the window, like Arc.
- **Arc-style sidebar controls:**
  - back, forward and reload sit at the top of the sidebar
  - below them is a URL pill: click it and the address box opens right there, like Arc
  - the pill also has copy-link and extensions buttons
- **Tidy sidebar header and edges:**
  - no profile switcher, recent-tabs or downloads clutter in the header
  - no window buttons floating over the page when the sidebar is closed
- **Arc-style Peek:**
  - the page behind a Peek is dimmed
  - round Close, Open as Tab and Split View buttons sit beside it
- **Arc-style Split View:**
  - each pane keeps a slim URL bar with back/forward and close
  - no title strip above the panes
- **Full screen like Arc:** the sidebar slides out only from the left edge, not when the pointer reaches the top.
- **⌘T opens a floating command bar** over the current tab instead of a new-tab page.
- **Calmer pinned tabs:**
  - no glow border or hover card
  - no group backgrounds
  - Arc's minus button on pinned tabs
- **Content lined up** with the URL pill.

## Install

Needs Dia in `/Applications` and the Xcode command line tools (`xcode-select --install`).

```sh
git clone https://github.com/HaoSophareth/arc-dia.git
cd arc-dia
./install.sh
```

The script:
1. Installs DiaTweaks if you don't have it.
2. Copies the tweak files in `ArcSidebar/` into `~/Library/Application Support/DiaPatches/local/`.
3. Turns on the settings above.
4. Builds and relaunches Dia.

Dia will quit and reopen during this.

DiaTweaks patches Dia and re-signs it on your Mac. That is not supported by The Browser Company, so use it at your own risk. If Dia crashes at launch, DiaTweaks turns local tweaks off for the next launch.

## Uninstall

- `./uninstall.sh` removes just the ArcSidebar tweak.
- `./uninstall.sh --all` removes DiaTweaks too and gives you stock Dia back.

## Tweaking

Spacing constants are at the top of `ArcSidebar/ArcSidebar.m` (`DPSideInset`, `DPRowHeight`, `DPRowInset`, `DPPillHeight`). After editing, rerun `./install.sh`.
