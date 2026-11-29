#!/bin/bash
# Turns on kashif.notch after `omarchy plugin add` has cloned it (and kashif.notifications).
# Safe to run again: every step checks before changing anything.
set -euo pipefail

plugins="$HOME/.config/omarchy/plugins"
bindings="$HOME/.config/hypr/bindings.lua"

[[ -f $plugins/kashif.notch/manifest.json ]] || { echo "kashif.notch is not installed in $plugins"; exit 1; }
if [[ ! -f $plugins/kashif.notifications/manifest.json ]]; then
  echo "kashif.notch needs its notifications service. Install it first:"
  echo "  omarchy plugin add <omarchy-notch-notifications repo URL> --yes"
  exit 1
fi

# 1. Bar: the notch replaces Omarchy's bar.
omarchy plugin enable kashif.notch

# 2. Notifications: the notch shows banners + history, so the stock corner toasts
#    and on-screen display step aside (the notch draws the OSD too).
omarchy plugin enable kashif.notifications
omarchy plugin disable omarchy.notifications || true
omarchy plugin disable omarchy.osd || true

# 3. Keybindings + blur: load the plugin's hypr/notch.lua from your bindings.lua.
if ! grep -q "kashif.notch/hypr/notch.lua" "$bindings" 2>/dev/null; then
  cp "$bindings" "$bindings.bak.$(date +%s)" 2>/dev/null || true
  cat >>"$bindings" <<'EOF'

-- ── Notch + side panel (kashif.notch plugin): its keybindings and blur ──
local notch = os.getenv("HOME") .. "/.config/omarchy/plugins/kashif.notch/hypr/notch.lua"
local f = io.open(notch); if f then f:close(); dofile(notch) end   -- skipped if the plugin is removed
EOF
  echo "Added the notch keybindings to $bindings"
fi

hyprctl reload >/dev/null
omarchy restart shell
echo "Done. Try SUPER+SPACE (launcher), SUPER+A (side panel), Esc (close everything)."
