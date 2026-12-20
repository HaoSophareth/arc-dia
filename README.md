# arc-dia

Make [Dia](https://www.diabrowser.com) look and feel like Arc on macOS. It builds on [DiaTweaks](https://github.com/JaceThings/DiaTweaks) and adds one tweak of its own, ArcSidebar.

## Before and after

Left is stock Dia. Right is Dia with arc-dia installed.

**Main window.** The top toolbar is gone. Back, forward, reload and a URL pill move into the sidebar, like Arc, so the page gets the full height.

| Stock Dia | With arc-dia |
|---|---|
| ![Stock Dia main window](screenshots/before-main.png) | ![Dia with arc-dia](screenshots/after-main.png) |

**⌘T.** Stock Dia opens a whole new tab page. With arc-dia, a compact command bar opens over the page you're on, like Arc's.

| Stock Dia | With arc-dia |
|---|---|
| ![Stock Dia Cmd+T](screenshots/before-cmdt.png) | ![arc-dia Cmd+T](screenshots/after-cmdt.png) |

**Sidebar top, up close.** Stock Dia puts the address bar in a toolbar over the page. arc-dia moves back, forward, reload and the URL pill into the sidebar, and removes the "Space 1" header.

| Stock Dia | With arc-dia |
|---|---|
| ![Stock Dia sidebar top](screenshots/before-top.png) | ![arc-dia sidebar top](screenshots/after-top.png) |

**Split View.** Stock Dia adds a strip across the top with the tab title and "+ Add". arc-dia removes the strip so the panes fill the window, and each pane keeps its own slim bar with a close button, like Arc.

| Stock Dia | With arc-dia |
|---|---|
| ![Stock Dia split view](screenshots/before-split.png) | ![arc-dia split view](screenshots/after-split.png) |

**Extensions.** With the toolbar gone, the puzzle icon in the URL pill lists your extensions. At the bottom are Manage Extensions… (remove, turn on or off, shortcuts) and Get More Extensions… (Chrome Web Store).

![arc-dia extensions menu](screenshots/after-ext.png)

## What you get

- **No top toolbar.** Pages fill the window, like Arc.
- **Arc-style sidebar controls:**
  - back, forward and reload sit at the top of the sidebar
  - below them is a URL pill: click it and the address box opens right there, like Arc
  - the pill also has copy-link and extensions buttons; the extensions menu has Manage Extensions… (remove, turn on/off, shortcuts) and Get More Extensions…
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
