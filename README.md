# Notch for Omarchy

> Part of [Graphite Glass for Omarchy](https://github.com/Kashif-Kamran/omarchy-graphite-glass), which installs the theme, notch, notifications and lock screen in one go.

![Notch over the Graphite Glass theme](screenshots/desktop.webp)

A Dynamic-Island style bar for [Omarchy](https://omarchy.org): a small pill at the top of
the screen that grows on hover, unfolds into a launcher, menus and a control centre, shows
notification banners and the volume/brightness OSD, plus a side panel that slides in from
the right.

## Features

- **Notch**: workspaces, time, Bluetooth, Wi-Fi, battery. Hover to peek (app, date, now
  playing); click for the control centre (Wi-Fi, Bluetooth, volume, brightness).
- **Launcher + menus** unfold out of the notch: apps, the Omarchy menu, the system menu.
- **Side panel** (`SUPER + A`), slides over your windows from the right:
  - batteries of the laptop and every connected Bluetooth/USB device (headphones,
    keyboard, mouse), with charging state and time left
  - CPU and memory
  - Claude session and weekly limits
  - notification history grouped per app into decks: click a deck to fan it out (one
    at a time), click a card to run its action and dismiss it, with Undo
- **Esc** closes every overlay on every monitor; the focused app still gets its Esc.
- Four styles: `notch`, `wide-notch`, `pill`, `wide-pill`.
- Colours follow the current Omarchy theme.

## Screenshots

| App launcher (`SUPER + SPACE`) | Omarchy menu (`SUPER + ALT + SPACE`) |
|---|---|
| ![Launcher](screenshots/launch.webp) | ![Omarchy menu](screenshots/menu.webp) |
| **System menu (`SUPER + ESCAPE`)** | **Side panel (`SUPER + A`)** |
| ![System menu](screenshots/system.webp) | ![Side panel](screenshots/side.webp) |

Shown with the [Graphite Glass theme](https://github.com/Kashif-Kamran/omarchy-graphite-glass-theme).

## Install

Needs Omarchy 4.x. Install the notifications service first (the notch reads its history),
then the notch, then run the installer:

```bash
omarchy plugin add https://github.com/Kashif-Kamran/omarchy-notch-notifications --yes
omarchy plugin add https://github.com/Kashif-Kamran/omarchy-notch --yes
bash ~/.config/omarchy/plugins/kashif.notch/install.sh
```

`install.sh` does four things, and you can do them by hand instead:

1. `omarchy plugin enable kashif.notch` (the notch replaces Omarchy's bar)
2. `omarchy plugin enable kashif.notifications`, then
   `omarchy plugin disable omarchy.notifications` and `omarchy plugin disable omarchy.osd`
3. adds these two lines to the end of `~/.config/hypr/bindings.lua`, loading the
   keybindings and blur in [`hypr/notch.lua`](hypr/notch.lua):
   ```lua
   local notch = os.getenv("HOME") .. "/.config/omarchy/plugins/kashif.notch/hypr/notch.lua"
   local f = io.open(notch); if f then f:close(); dofile(notch) end
   ```
4. `hyprctl reload` and `omarchy restart shell`

## Keybindings

| Keys | Action |
|---|---|
| `SUPER + SPACE` | App launcher |
| `SUPER + ALT + SPACE` | Omarchy menu |
| `SUPER + ESCAPE` | System menu |
| `SUPER + SHIFT + B` | Bluetooth page |
| `SUPER + A` | Side panel: batteries, system, Claude, notifications |
| `CTRL + SUPER + ALT + SPACE` | Cycle notch style |
| `Esc` | Close every overlay on all monitors |

They replace Omarchy's defaults on the same keys. To change one, edit `hypr/notch.lua`
(or override it later in your own `bindings.lua`).

## Optional

- **Fonts**: uses SF Pro if installed, else Inter, else Noto Sans.
- **Claude limits** come from `omarchy-agent-usage-claude` (ships with Omarchy); the
  row shows "No data" without a Claude login.
- **Earbud batteries**: most earbuds only report their battery to Linux with BlueZ's
  experimental mode on:
  ```bash
  sudo sed -i 's/^#\?Experimental *=.*/Experimental = true/' /etc/bluetooth/main.conf
  sudo systemctl restart bluetooth
  ```

## Uninstall

```bash
omarchy plugin enable omarchy.bar
omarchy plugin enable omarchy.notifications
omarchy plugin enable omarchy.osd
omarchy plugin remove kashif.notch --yes
omarchy plugin remove kashif.notifications --yes
```

Then delete the two `kashif.notch` lines from `~/.config/hypr/bindings.lua` (they are
skipped harmlessly once the plugin is gone) and run `hyprctl reload`.

## License

MIT, see [LICENSE](LICENSE).
