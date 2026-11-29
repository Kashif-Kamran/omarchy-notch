-- kashif.notch — Hyprland side: keybindings + blur for the notch and side panel.
-- Enable by adding these two lines at the END of ~/.config/hypr/bindings.lua
-- (install.sh does it for you):
--   local notch = os.getenv("HOME") .. "/.config/omarchy/plugins/kashif.notch/hypr/notch.lua"
--   local f = io.open(notch); if f then f:close(); dofile(notch) end

-- ── Blur behind the notch and the side panel ──────────────────
-- ignore_alpha keeps the click-through transparent margins unblurred.
hl.layer_rule({ match = { namespace = "kashif-notch" }, blur = true, ignore_alpha = 0.3 })

-- ── Launcher and menus unfold out of the notch ────────────────
hl.unbind("SUPER + SPACE")        -- was: Omarchy apps launcher
hl.unbind("SUPER + ALT + SPACE")  -- was: Omarchy menu
hl.unbind("SUPER + ESCAPE")       -- was: System menu
o.bind("SUPER + SPACE", "App launcher", "omarchy-shell notch open launch")
o.bind("SUPER + ALT + SPACE", "Omarchy menu", "omarchy-shell notch open menu")
o.bind("SUPER + ESCAPE", "System menu", "omarchy-shell notch open system")

-- ── Control centre pages ──────────────────────────────────────
hl.unbind("SUPER + SHIFT + B")    -- was: Browser (also on SUPER + B by default)
o.bind("SUPER + SHIFT + B", "Bluetooth", "omarchy-shell notch open bt")
hl.unbind("SUPER + CTRL + A")    -- was: Omarchy audio panel (needs its bar widget, which the notch has none of)
o.bind("SUPER + CTRL + A", "Microphone", "omarchy-shell notch open mic")

-- ── Side panel: batteries, CPU/RAM, Claude limits + notifications ──
hl.unbind("SUPER + A")
o.bind("SUPER + A", "Notifications + Insights", "omarchy-shell notch side")

-- ── Notch style: notch | wide-notch | pill | wide-pill ────────
o.bind("CTRL + SUPER + ALT + SPACE", "Cycle notch style", "omarchy-shell notch cycleStyle")

-- ── Esc closes every overlay (side panel, notch panels, banners) on all monitors ──
-- Non-consuming: the focused app still receives Esc. Handled by a Quickshell
-- GlobalShortcut in Notch.qml, so no process is spawned per keypress.
o.bind("ESCAPE", nil, hl.dsp.global("quickshell:closeAll"), { non_consuming = true })
