import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Mpris
import Quickshell.Services.UPower
import Quickshell.Bluetooth
import QtQuick
import qs.Commons as Commons
// Omarchy's OSD icon/value logic, so every `omarchy-osd` caller renders the same.
import "file:///usr/share/omarchy/shell/plugins/osd/OsdModel.js" as OsdModel

// Dynamic-island top notch. One translucent, blurred shape hanging from the
// top edge, coloured from the current Omarchy theme:
//   rest  — small pill: workspaces · time · Bluetooth · Wi-Fi · battery (only while connected)
//   peek  — on hover it grows: app, time + date, now playing, battery
//   launch — SUPER+SPACE apps / SUPER+ALT+SPACE menu unfold out of it (Launcher.qml).
//   info   — SUPER+U Insights: look-only metrics under the header (Insights.qml).
//   open  — click: the control centre unfolds out of it (ControlCenter.qml).
//   osd   — volume / brightness / mic / … (`omarchy-osd`): pill widens to a meter.
//   notify — a new notification: banner under the header (Omarchy's service,
//           cloned as kashif.notifications, keeps running but draws no toasts).
//           Click the header row or anywhere outside to close.
// Content sits at its FINAL position inside a clip, and its visibility is
// derived from how open the shape actually is, so layers can never overlap.
// Blur comes from a Hyprland layer rule on the "kashif-notch" namespace.
// The launcher comes in a later step.
Item {
  id: root

  // Host-injected (declared so the shell can hand them over).
  property string omarchyPath: ""
  property var barConfig: ({})
  property var shell: null
  property var manifest: null
  property var pluginRegistry: null
  property var barWidgetRegistry: null

  // ── Design tokens (theme-driven) ────────────────────────────
  readonly property color themeBg: Commons.Color.background
  readonly property color themeFg: Commons.Color.foreground
  readonly property color accent: Commons.Color.accent
  readonly property color warn: Commons.Color.urgent

  function withAlpha(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }

  // Surface is a darker cut of the theme background so it reads as "hardware".
  readonly property color surface: withAlpha(Qt.darker(themeBg, 1.45), 0.78)
  readonly property color card: withAlpha(themeFg, 0.07)
  readonly property color cardHover: withAlpha(themeFg, 0.12)
  readonly property color hairline: withAlpha(themeFg, 0.08)
  readonly property color fg: Qt.lighter(themeFg, 1.12)
  readonly property color dim: withAlpha(themeFg, 0.62)
  readonly property color faint: withAlpha(themeFg, 0.2)

  // SF Pro (Text for UI sizes, Display for the big clock), else Inter, else Noto Sans.
  readonly property string fontFamily: Qt.fontFamilies().indexOf("SF Pro Text") >= 0 ? "SF Pro Text" : Qt.fontFamilies().indexOf("Inter") >= 0 ? "Inter" : "Noto Sans"
  readonly property string displayFamily: Qt.fontFamilies().indexOf("SF Pro Display") >= 0 ? "SF Pro Display" : fontFamily
  readonly property string iconFont: "JetBrainsMono Nerd Font"

  readonly property int restW: 228
  readonly property int restH: 32
  readonly property int peekW: 580
  readonly property int peekH: 104
  readonly property int restRadius: 16
  readonly property int peekRadius: 24
  readonly property int earR: 10         // concave corners that melt the notch into the screen edge
  readonly property int ccW: peekW   // same width as the hover state: pulling down only grows it downward
  readonly property int ccMaxH: 600   // window room; the panel itself sizes to its content
  readonly property int ccRadius: 28
  // Rounded screen corners: window radius (17) + screen-edge gap (6), so the
  // display's curve is concentric with the windows'.
  readonly property int screenCornerR: 23
  readonly property int morphMs: 360    // same curve and duration both ways

  // ── Shared state ────────────────────────────────────────────

  // Hide/show with Omarchy's own toggle (SUPER+SHIFT+SPACE → `omarchy toggle bar`),
  // same contract as the stock bar: presence of the bar-off flag = hidden.
  property bool barHidden: false
  readonly property string home: Quickshell.env("HOME")
  readonly property string omarchyRoot: omarchyPath || Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy"
  Process {
    id: barHiddenProbe
    running: true
    command: ["bash", "-c", "[[ -f $HOME/.local/state/omarchy/toggles/bar-off ]] && echo yes || echo no"]
    stdout: SplitParser { onRead: function(line) { root.barHidden = String(line).trim() === "yes" } }
  }
  // Watch the directory: FileView can't observe a flag file that doesn't exist yet.
  FileView {
    path: root.home + "/.local/state/omarchy/toggles"
    watchChanges: true
    printErrors: false
    onFileChanged: barHiddenProbe.running = true
  }
  // 0 = shown, 1 = fully tucked above the screen edge. Two transitions so hiding
  // and showing each get their own curve.
  Item {
    id: slider
    property real v: 0
    states: State { name: "hidden"; when: root.barHidden; PropertyChanges { slider.v: 1 } }
    transitions: [
      Transition { to: "hidden"; NumberAnimation { property: "v"; duration: 300; easing.type: Easing.InCubic } },
      Transition { from: "hidden"; NumberAnimation { property: "v"; duration: 420; easing.type: Easing.OutQuint } }
    ]
  }

  // `omarchy-shell notch open wifi|bt` (SUPER+SHIFT+W / SUPER+SHIFT+B in
  // hypr/bindings.lua) opens the control centre straight on that page, on the
  // focused monitor. Pressing it again while that page is showing closes it.
  signal pageRequested(string page)
  // Esc anywhere: close the side panel and every notch (panels, launcher, banners)
  // on all monitors. Hyprland sends it via a non-consuming global shortcut
  // (hypr/bindings.lua), so the focused app still gets its Esc.
  signal closeAllRequested()
  function closeAll() { sidePanel.open = false; root.closeAllRequested() }
  GlobalShortcut {
    name: "closeAll"
    description: "Close notch panels, side panel and notification banners"
    onPressed: root.closeAll()
  }
  IpcHandler {
    target: "notch"
    function open(page: string): void { root.pageRequested(page) }
    // SUPER+A: right-edge panel with Insights + notifications (SidePanel.qml).
    function side(): void { sidePanel.toggle() }
    function closeAll(): void { root.closeAll() }
    // Notch style, like a theme: notch | wide-notch | pill | wide-pill.
    // CTRL+SUPER+ALT+SPACE cycles; setStyle picks one directly.
    function cycleStyle(): void { root.setStyle(root.styles[(root.styles.indexOf(root.style) + 1) % root.styles.length], true) }
    function setStyle(name: string): string { return root.setStyle(name, true) ? "ok" : "unknown style: " + name }
    function getStyle(): string { return root.style }
    // Flip one axis, keep the other.
    function toggleWide(): void { root.setStyle((root.wide ? "" : "wide-") + (root.detached ? "pill" : "notch"), true) }
    function toggleDetached(): void { root.setStyle((root.wide ? "wide-" : "") + (root.detached ? "notch" : "pill"), true) }
  }

  // ── Notch style, remembered across restarts in a state file. ──
  //   notch      — attached to the top edge, compact (with curved "ears")
  //   wide-notch — attached, control-centre width: now playing, Wi-Fi name, battery %
  //   pill       — floating Dynamic-Island pill below the edge, compact
  //   wide-pill  — floating, wide
  readonly property var styles: ["notch", "wide-notch", "pill", "wide-pill"]
  readonly property var styleNames: ({ "notch": "Notch", "wide-notch": "Wide notch", "pill": "Pill", "wide-pill": "Wide pill" })
  property string style: "notch"
  readonly property string styleFile: home + "/.local/state/kashif-notch/style"
  property bool styleLoaded: false
  readonly property bool wide: style.indexOf("wide") === 0
  // Detached pill: floats floatGap below the edge, all four corners round, no ears.
  readonly property bool detached: style.indexOf("pill") >= 0
  function setStyle(name, announce) {
    if (styles.indexOf(name) < 0) return false
    style = name
    Quickshell.execDetached(["sh", "-c", "mkdir -p \"$(dirname \"$1\")\" && printf %s \"$2\" > \"$1\"", "sh", styleFile, name])
    if (announce) osdRequested({ icon: "display", message: styleNames[name], duration: 1100 })
    return true
  }
  Process {
    running: true
    // Older setups only had the "wide" flag file: read that as wide-notch.
    command: ["sh", "-c", "cat \"$1\" 2>/dev/null || { [ -e \"$2\" ] && echo wide-notch; } || echo notch",
              "sh", root.styleFile, root.home + "/.local/state/kashif-notch/wide"]
    stdout: SplitParser { onRead: function(line) { var n = String(line).trim(); if (root.styles.indexOf(n) >= 0) root.style = n; root.styleLoaded = true } }
  }
  property real floatGap: detached ? 6 : 0
  Behavior on floatGap { NumberAnimation { duration: 320; easing.type: Easing.OutQuint } }
  readonly property real attachedK: 1 - floatGap / 6   // 1 = attached look, 0 = floating

  // ── OSD: every `omarchy-osd` call (volume, brightness, mic, keyboard light…)
  // lands here; Omarchy's own OSD plugin is disabled in shell.json.
  signal osdRequested(var p)
  IpcHandler {
    target: "osd"
    function show(payloadJson: string): string {
      try { root.osdRequested(JSON.parse(payloadJson)) } catch (e) { return "error" }
      return "ok"
    }
    function close(): string { return "ok" }
    function state(): string { return "closed" }
    function ping(): string { return "ok" }
  }

  // ── Notifications: Omarchy's service mirrors each on-screen popup to a JSON
  // file; the notch shows a banner for each new one (Focus/DND respected,
  // since silenced notifications never become popups).
  readonly property string popupDir: home + "/.local/state/omarchy/notifications"
  property var popups: []          // on-screen popups, newest first
  property var seenPopups: ({})    // keys already announced
  property bool popupsPrimed: false
  signal noteArrived(var note)
  function popupKey(n) { return n.timestamp + "-" + n.originalId }
  Process {
    id: popupProbe
    command: ["sh", "-c", "awk 1 \"$HOME\"/.local/state/omarchy/notifications/*.json 2>/dev/null || true"]
    stdout: StdioCollector {
      onStreamFinished: {
        var out = []
        text.split("\n").forEach(function(line) {
          line = line.trim()
          if (!line) return
          try { out.push(JSON.parse(line)) } catch (e) {}
        })
        out.sort(function(a, b) { return b.timestamp - a.timestamp })
        root.popups = out
        var seen = root.seenPopups
        for (var i = out.length - 1; i >= 0; i--) {
          var key = root.popupKey(out[i])
          if (seen[key]) continue
          seen[key] = true
          // Don't replay popups that were already up when the shell started.
          if (root.popupsPrimed) root.noteArrived(out[i])
        }
        root.seenPopups = seen
        root.popupsPrimed = true
      }
    }
  }
  // Debounced: the service writes/removes files in quick bursts.
  Timer { id: popupDebounce; interval: 120; onTriggered: if (popupProbe.running) restart(); else popupProbe.running = true }
  FileView {
    path: root.popupDir
    watchChanges: true
    printErrors: false
    onFileChanged: popupDebounce.restart()
  }
  Component.onCompleted: popupProbe.running = true
  function dismissNote(n) {
    if (n) Quickshell.execDetached(["omarchy-shell", "notifications", "dismiss", String(n.summary || "")])
  }
  function invokeNote(n) {
    if (!n) return
    try {
      var argv = JSON.parse(n.execArgv || "[]")
      if (argv && argv.length) Quickshell.execDetached(argv)
    } catch (e) {}
    dismissNote(n)
  }

  // `omarchy-toggle-bar` nudges this target in case the directory watch went quiet.
  IpcHandler {
    target: "omarchy.bar"
    function syncHidden(): void { barHiddenProbe.running = true }
  }

  SystemClock { id: clock; precision: SystemClock.Minutes }

  readonly property var player: {
    var ps = Mpris.players ? Mpris.players.values : []
    for (var i = 0; i < ps.length; i++) if (ps[i].isPlaying) return ps[i]
    for (var j = 0; j < ps.length; j++) if (ps[j].trackTitle) return ps[j]
    return null
  }

  readonly property var battery: UPower.displayDevice
  readonly property int batteryPct: battery && battery.isPresent ? Math.round(battery.percentage * 100) : -1
  readonly property bool charging: battery && (battery.state === UPowerDeviceState.Charging || battery.state === UPowerDeviceState.FullyCharged)

  // Wi-Fi: radio on/off, and signal 0..100 (-1 when not connected).
  property bool wifiOn: false
  property int wifi: -1
  property string ssid: ""
  Process {
    id: wifiProbe
    // Line 1: radio state. Line 2: "<signal>:<ssid>" of the connected network (SSID may contain "\:").
    command: ["sh", "-c", "nmcli -t radio wifi; nmcli -t -f IN-USE,SIGNAL,SSID dev wifi list --rescan no 2>/dev/null | awk '/^\\*:/{print substr($0, 3); exit}'"]
    stdout: StdioCollector {
      onStreamFinished: {
        var l = text.trim().split("\n")
        root.wifiOn = l[0] === "enabled"
        var net = root.wifiOn && l.length > 1 ? l[1] : ""
        var i = net.indexOf(":")
        root.wifi = i > 0 ? parseInt(net.slice(0, i)) : -1
        root.ssid = i > 0 ? net.slice(i + 1).replace(/\\:/g, ":") : ""
      }
    }
  }
  Timer { interval: 10000; running: true; repeat: true; triggeredOnStart: true; onTriggered: wifiProbe.running = true }
  // Re-probe as soon as NetworkManager reports a change (toggle, connect, drop).
  Process {
    running: true
    command: ["nmcli", "monitor"]
    stdout: SplitParser { onRead: wifiKick.restart() }
  }
  Timer { id: wifiKick; interval: 300; onTriggered: wifiProbe.running = true }

  readonly property bool btConnected: {
    var ds = Bluetooth.devices ? Bluetooth.devices.values : []
    for (var i = 0; i < ds.length; i++) if (ds[i].connected) return true
    return false
  }

  readonly property var activeEntry: {
    var t = ToplevelManager.activeToplevel
    return t ? DesktopEntries.heuristicLookup(t.appId) : null
  }
  readonly property string activeName: {
    var t = ToplevelManager.activeToplevel
    if (!t) return "Desktop"
    if (activeEntry && activeEntry.name) return activeEntry.name
    var parts = String(t.appId || "").split(".")
    var s = parts[parts.length - 1] || "Desktop"
    return s.charAt(0).toUpperCase() + s.slice(1)
  }

  function focusWorkspace(id) {
    Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.focus({ workspace = \"" + id + "\" })"])
  }

  function clamp01(v) { return Math.max(0, Math.min(1, v)) }
  function lerp(a, b, t) { return a + (b - a) * t }

  SidePanel { id: sidePanel; ui: root }

  // ── One notch per monitor ───────────────────────────────────
  Variants {
    model: Quickshell.screens

    delegate: Component {
      PanelWindow {
        id: win
        required property var modelData
        screen: modelData

        anchors { top: true; left: true; right: true }
        implicitHeight: Math.max(root.peekH, root.ccMaxH) + 12 + root.floatGap
        color: "transparent"
        surfaceFormat.opaque: false
        // Give the space back only once the notch is fully gone; reclaim it as soon
        // as it starts coming back, so it drops into an already-open slot.
        exclusionMode: slider.v >= 0.999 ? ExclusionMode.Ignore : ExclusionMode.Normal
        exclusiveZone: root.restH + root.floatGap
        WlrLayershell.namespace: "kashif-notch"
        WlrLayershell.layer: WlrLayer.Top
        // Keyboard only on demand while open, so Esc can close it once you've
        // interacted with the panel; apps keep their keyboard otherwise.
        // The launcher needs the keyboard at once (Exclusive: Esc / launching closes
        // it); the control centre only on demand.
        WlrLayershell.keyboardFocus: notch.mode === "launch" ? WlrKeyboardFocus.Exclusive
                                   : notch.mode === "open" || notch.mode === "info" ? WlrKeyboardFocus.OnDemand
                                   : WlrKeyboardFocus.None

        // While the control centre is open, three invisible strips (left of, right of
        // and below the panel) catch outside clicks and Esc and close it. Nothing
        // covers the panel itself, so its controls get their clicks. Sized from the
        // panel's final size, not the animating one, so they don't resize per frame.
        // Never give these (or anything) Exclusive keyboard focus: Hyprland then
        // routes every click on screen to that one layer, which froze the panel.
        ScrimStrip {
          notchItem: notch
          screen: win.modelData
          anchors { top: true; bottom: true; left: true }
          implicitWidth: (win.modelData.width - root.ccW) / 2
        }
        ScrimStrip {
          notchItem: notch
          screen: win.modelData
          anchors { top: true; bottom: true; right: true }
          implicitWidth: (win.modelData.width - root.ccW) / 2
        }
        ScrimStrip {
          notchItem: notch
          screen: win.modelData
          anchors { bottom: true; left: true }
          margins.left: (win.modelData.width - root.ccW) / 2
          implicitWidth: root.ccW
          implicitHeight: win.modelData.height - notch.panelHeight - root.floatGap
        }

        Connections {
          target: root
          function onCloseAllRequested() { if (notch.mode !== "rest") notch.mode = "rest" }
          function onPageRequested(page) {
            if (Hyprland.focusedMonitor && Hyprland.focusedMonitor.name !== win.modelData.name) return
            // "launch" = apps (SUPER+SPACE), "menu" = Omarchy menu (SUPER+ALT+SPACE),
            // "system" = the menu's System/power section (SUPER+ESCAPE).
            // Same key again closes it; the other key switches view.
            if (page === "launch" || page === "menu" || page === "system") {
              var view = page === "launch" ? "apps" : "menu"
              var start = page === "system" ? "system" : "root"
              if (notch.mode === "launch" && launcher.view === view && (view === "apps" || launcher.startId === start)) { notch.mode = "rest"; return }
              // Set the view up BEFORE opening, so the shape animates straight to
              // that view's height instead of the previous one and then re-adjusting.
              launcher.reset(view, start)
              notch.mode = "launch"
              return
            }
            // "insights" (SUPER+U) and "notes" (SUPER+N) share the info slot; the same
            // key closes it, the other key switches to it.
            if (page === "insights" || page === "notes") {
              if (notch.mode === "info" && notch.infoPage === page) { notch.mode = "rest"; return }
              notch.infoPage = page
              notch.mode = "info"
              return
            }
            if (notch.mode === "open" && ccBody.page === page) { notch.mode = "rest"; return }
            ccBody.openPage(page)   // before opening: animate straight to that page's height
            notch.mode = "open"
          }
        }

        // Per-monitor hide state: tucked away only while the bar is hidden AND the
        // notch is resting. (The root `slider` still drives the window space, so
        // summoning a panel while hidden floats it over windows instead of
        // reflowing them.)
        Item {
          id: hider
          property real v: 0
          states: State { name: "hidden"; when: root.barHidden && notch.mode === "rest"; PropertyChanges { hider.v: 1 } }
          transitions: [
            Transition { to: "hidden"; NumberAnimation { property: "v"; duration: 300; easing.type: Easing.InCubic } },
            Transition { from: "hidden"; NumberAnimation { property: "v"; duration: 420; easing.type: Easing.OutQuint } }
          ]
        }

        // While hidden: push the mouse against the top edge, around the middle,
        // and the notch slides down into its peek view (like macOS's auto-hiding
        // menu bar). Its own hover handling takes over from there.
        PanelWindow {
          screen: win.modelData
          visible: root.barHidden && notch.mode === "rest"
          anchors.top: true
          implicitWidth: root.peekW
          implicitHeight: 2
          color: "transparent"
          exclusionMode: ExclusionMode.Ignore
          WlrLayershell.namespace: "kashif-reveal"
          WlrLayershell.layer: WlrLayer.Top
          WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
          MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            onEntered: { notch.mode = "peek"; revealCheck.restart() }
          }
        }

        // Rounded screen corners, one tiny overlay per corner.
        ScreenCorner { screen: win.modelData; anchors { top: true; left: true } corner: 0 }
        ScreenCorner { screen: win.modelData; anchors { top: true; right: true } corner: 1 }
        ScreenCorner { screen: win.modelData; anchors { bottom: true; left: true } corner: 2 }
        ScreenCorner { screen: win.modelData; anchors { bottom: true; right: true } corner: 3 }

        readonly property bool isFocusedMonitor: !Hyprland.focusedMonitor || Hyprland.focusedMonitor.name === win.modelData.name

        // OSD: only over a resting (or already-showing OSD) notch; open panels
        // already show their own sliders.
        Connections {
          target: root
          function onOsdRequested(p) {
            if (!win.isFocusedMonitor) return
            if (notch.mode !== "rest" && notch.mode !== "osd") return
            var st = OsdModel.stateForShow(p.icon || "", p.message || "",
                                           p.value === undefined ? "" : String(p.value),
                                           p.max === undefined ? "100" : String(p.max),
                                           p.progressText || "",
                                           p.duration === undefined ? "1200" : String(p.duration))
            notch.osdIcon = st.icon
            notch.osdKind = String(p.icon || "").toLowerCase()
            notch.osdHasProgress = st.hasProgress
            notch.osdValue = st.maxValue > 0 ? st.value / st.maxValue : 0
            notch.osdText = st.message
            notch.mode = "osd"
            osdTimer.interval = st.duration > 0 ? st.duration : 1500
            osdTimer.restart()
          }
          function onNoteArrived(n) {
            if (!win.isFocusedMonitor) return
            // Never interrupt the control centre or the launcher.
            if (notch.mode === "open" || notch.mode === "launch" || notch.mode === "info") return
            notch.note = n
            notch.mode = "notify"
          }
          function onPopupsChanged() {
            // The banner's popup expired or was dismissed elsewhere: fold back.
            if (notch.mode !== "notify" || !notch.note) return
            var key = root.popupKey(notch.note)
            for (var i = 0; i < root.popups.length; i++) if (root.popupKey(root.popups[i]) === key) return
            notch.mode = "rest"
          }
        }

        // Only the island itself takes input; the rest of the strip is click-through.
        // Explicit geometry so the input area follows the shape as it grows into
        // the control centre (an item-based region didn't track the resize).
        mask: Region { x: notch.x; y: notch.y; width: notch.width; height: notch.height }

        Rectangle {
          id: notch

          // "rest" | "peek" | "open" | "launch" | "info" | "osd" | "notify"
          property string mode: "rest"
          property string infoPage: "insights"   // which panel the info slot shows: insights | notes
          property real corner: root.restRadius
          // Header row + control centre content + bottom padding (14, same as the sides).
          readonly property real ccHeight: 48 + ccBody.implicitHeight + 14
          // Animated with the shape by the same transition, so everything moves on one curve:
          //   pt — 0 rest layout, 1 peek layout (shared elements glide between the two)
          //   ct — 0 closed, 1 control centre open
          property real pt: 0
          property real ct: 0
          //   lt — 0 closed, 1 launcher open (shares the control-centre header layout)
          property real lt: 0
          //   it — 0 closed, 1 Insights open (shares the control-centre header layout)
          property real it: 0
          //   ot — OSD meter, nt — notification banner
          property real ot: 0
          property real nt: 0

          property string osdIcon: ""
          property string osdKind: ""   // the OSD's icon key: volume*, brightness, keyboard, mic*…
          // Wide bar: what the meter is acting on, e.g. "Speaker · Built-in", "Buds · Bluetooth".
          readonly property var osdContext: {
            var k = osdKind
            if (k.indexOf("volume") === 0 || k === "mute" || k === "muted") {
              var sk = ccBody.sink
              var nm = String(sk ? sk.name || "" : "")
              var props = sk && sk.properties ? sk.properties : ({})
              var api = String(props["device.api"] || ""), bus = String(props["device.bus"] || "")
              var desc = String(sk ? sk.description || "" : "")
              var kind = api === "bluez5" || nm.indexOf("bluez") === 0 ? "Bluetooth"
                       : bus === "usb" || nm.indexOf("usb") >= 0 ? "USB"
                       : /hdmi|displayport/i.test(ccBody.outputName) ? "Display audio" : "Built-in"
              // Short, human name: "AB13X USB Audio" → "AB13X"; built-ins keep "Speaker"/"Headphones".
              var name = ccBody.outputName || "Output"
              if (kind === "USB") name = name.replace(/\s*USB\s*Audio\s*$/i, "") || name
              var headset = /head(set|phone)/i.test(desc + " " + name)
              return { glyph: kind === "Bluetooth" ? "󰂰" : kind === "Display audio" ? "󰡁" : headset ? "󰋋" : kind === "USB" ? "󰕓" : "󰓃",
                       name: name, sub: ccBody.muted ? "Muted" : kind }
            }
            if (k === "brightness" || k === "display") return { glyph: "󰌢", name: "Display", sub: "Built-in" }
            if (k === "keyboard") return { glyph: "󰌌", name: "Keyboard", sub: "Backlight" }
            if (k.indexOf("mic") === 0 || k.indexOf("microphone") === 0) return { glyph: "󰍬", name: "Microphone", sub: k.indexOf("off") > 0 || k.indexOf("mute") > 0 ? "Muted" : "Input" }
            return null
          }
          property bool osdHasProgress: false
          property real osdValue: 0
          property string osdText: ""
          // Wide bar: keep its full width (no shrink-and-spring), the meter just grows longer.
          readonly property real osdWidth: root.wide ? root.ccW
                                         : osdHasProgress ? 300 : Math.min(root.peekW, Math.max(240, osdMessage.implicitWidth + 84))
          property var note: null
          // Clamped so the spring overshoot doesn't push content past its spot.
          readonly property real t: root.clamp01(pt)
          readonly property real c: root.clamp01(ct + lt + it)
          // Extras appear only once the shape can hold them.
          readonly property real peekReveal: root.clamp01((pt - 0.55) / 0.4)
          readonly property real ccReveal: root.clamp01((ct - 0.5) / 0.45)
          readonly property real launchReveal: root.clamp01((lt - 0.5) / 0.45)
          readonly property real infoReveal: root.clamp01((it - 0.5) / 0.45)
          readonly property real osdReveal: root.clamp01((ot - 0.35) / 0.5)
          readonly property real notifyReveal: root.clamp01((nt - 0.5) / 0.45)

          anchors.horizontalCenter: parent.horizontalCenter
          // Hidden: slide up past the screen edge (ears included) — but only while
          // resting. Peek / control centre / launcher bring it down even when the
          // bar is hidden. Clamped so it never leaves the top edge (no sliver of gap).
          y: root.floatGap - Math.max(0, hider.v) * (height + root.earR + 4 + root.floatGap)
          // Resting width: the compact pill, or the wide bar (CTRL+SUPER+ALT+SPACE).
          property real wt: root.wide ? 1 : 0
          Behavior on wt { NumberAnimation { duration: root.morphMs + 40; easing.type: Easing.OutQuint } }
          // Wide-bar extras show only while resting.
          readonly property real wideReveal: wt * (1 - Math.max(t, c, osdReveal, notifyReveal))
          width: root.lerp(root.restW, root.ccW, wt)
          height: root.restH
          color: root.surface
          topLeftRadius: corner * (1 - root.attachedK)
          topRightRadius: corner * (1 - root.attachedK)
          bottomLeftRadius: corner
          bottomRightRadius: corner
          Behavior on color { ColorAnimation { duration: 400 } }
          // Page changes inside the control centre resize it smoothly. (State
          // transitions take precedence over this while opening/closing.)
          Behavior on height { enabled: notch.mode === "open" || notch.mode === "launch" || notch.mode === "info"; NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }

          // "rest" is an explicit state rather than the default one: reverting to the
          // default after an interrupted transition (a banner dismissed while still
          // opening) could leave height unbound and stuck at the banner's size.
          state: mode
          states: [
            State {
              name: "rest"
              PropertyChanges {
                notch.width: root.lerp(root.restW, root.ccW, notch.wt)
                notch.height: root.restH
                notch.corner: root.restRadius
                notch.pt: 0; notch.ct: 0; notch.lt: 0; notch.it: 0; notch.ot: 0; notch.nt: 0
              }
            },
            State {
              name: "peek"
              PropertyChanges { notch.width: root.peekW; notch.height: root.peekH; notch.corner: root.peekRadius; notch.pt: 1 }
            },
            State {
              name: "open"
              PropertyChanges { notch.width: root.ccW; notch.height: notch.ccHeight; notch.corner: root.ccRadius; notch.ct: 1 }
            },
            State {
              name: "osd"
              PropertyChanges { notch.width: notch.osdWidth; notch.height: root.restH + 6; notch.corner: (root.restH + 6) / 2; notch.ot: 1 }
            },
            State {
              name: "notify"
              PropertyChanges { notch.width: root.peekW; notch.height: 82; notch.corner: root.peekRadius; notch.nt: 1 }
            },
            State {
              name: "launch"
              PropertyChanges { notch.width: root.ccW; notch.height: notch.launchHeight; notch.corner: root.ccRadius; notch.lt: 1 }
            },
            State {
              name: "info"
              PropertyChanges { notch.width: root.ccW; notch.height: notch.infoHeight; notch.corner: root.ccRadius; notch.it: 1 }
            }
          ]
          transitions: [
            // Hover pill ↔ peek: a small spring (same both ways).
            Transition {
              from: "rest"; to: "peek"
              ParallelAnimation {
                NumberAnimation { properties: "width,height,pt,ct,lt,it,ot,nt"; duration: root.morphMs; easing.type: Easing.OutBack; easing.overshoot: 0.45 }
                NumberAnimation { property: "corner"; duration: root.morphMs; easing.type: Easing.OutCubic }
              }
            },
            Transition {
              from: "peek"; to: "rest"
              ParallelAnimation {
                NumberAnimation { properties: "width,height,pt,ct,lt,it,ot,nt"; duration: root.morphMs; easing.type: Easing.OutBack; easing.overshoot: 0.45 }
                NumberAnimation { property: "corner"; duration: root.morphMs; easing.type: Easing.OutCubic }
              }
            },
            // OSD: the pill springs a little wider, and back.
            Transition {
              from: "rest"; to: "osd"
              ParallelAnimation {
                NumberAnimation { properties: "width,height,pt,ct,lt,it,ot,nt"; duration: root.morphMs; easing.type: Easing.OutBack; easing.overshoot: 0.6 }
                NumberAnimation { property: "corner"; duration: root.morphMs; easing.type: Easing.OutCubic }
              }
            },
            Transition {
              from: "osd"; to: "rest"
              ParallelAnimation {
                NumberAnimation { properties: "width,height,pt,ct,lt,it,ot,nt"; duration: root.morphMs; easing.type: Easing.OutBack; easing.overshoot: 0.6 }
                NumberAnimation { property: "corner"; duration: root.morphMs; easing.type: Easing.OutCubic }
              }
            },
            // Tall panels (control centre, launcher): no overshoot, which on a
            // ~450px panel read as "opens too far, then re-adjusts".
            Transition {
              ParallelAnimation {
                NumberAnimation { properties: "width,height,pt,ct,lt,it,ot,nt"; duration: root.morphMs + 40; easing.type: Easing.OutQuint }
                NumberAnimation { property: "corner"; duration: root.morphMs + 40; easing.type: Easing.OutQuint }
              }
            }
          ]

          // Hover peeks (not while the control centre is open). Hysteresis: brushing
          // past doesn't open it; leaving closes almost at once.
          HoverHandler {
            id: notchHover
            onHoveredChanged: {
              if (hovered) { closeTimer.stop(); openTimer.restart() }
              else { openTimer.stop(); closeTimer.restart() }
            }
          }
          Timer { id: openTimer; interval: 70; onTriggered: if (notch.mode === "rest") notch.mode = "peek" }
          Timer { id: closeTimer; interval: 100; onTriggered: if (notch.mode === "peek") notch.mode = "rest" }
          Timer { id: osdTimer; interval: 1200; onTriggered: if (notch.mode === "osd") notch.mode = notchHover.hovered ? "peek" : "rest" }
          // Banner stays ~5s, paused while hovered.
          Timer {
            interval: 5000
            running: notch.mode === "notify" && !notchHover.hovered
            onTriggered: notch.mode = "rest"
          }
          // After a top-edge reveal: if the pointer isn't actually on the notch
          // (it slid in under a still cursor, then you moved away), tuck it back.
          Timer { id: revealCheck; interval: 1200; onTriggered: if (notch.mode === "peek" && !notchHover.hovered) notch.mode = "rest" }

          Item {
            id: keyCatcher
            focus: true
            Keys.onEscapePressed: notch.mode = "rest"
          }
          onModeChanged: if (mode === "open" || mode === "info") keyCatcher.forceActiveFocus()
          // Header row + launcher content + bottom padding.
          readonly property real launchHeight: 48 + launcher.implicitHeight + 14
          // Final height of whichever panel is up (the click-catcher strips use it).
          readonly property real infoHeight: 48 + (infoPage === "notes" ? notesPanel.implicitHeight : insights.implicitHeight) + 14
          readonly property real panelHeight: mode === "launch" ? launchHeight : mode === "info" ? infoHeight : ccHeight

          // Click opens the control centre. While open, only the header row closes
          // it, so clicks in the gaps between controls don't. Declared before the
          // content so buttons, sliders and the list win their own clicks.
          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: function(mouse) {
              if (notch.mode === "info" && notch.infoPage === "insights") notch.mode = "rest"   // look-only: any click closes
              else if (notch.mode === "open" || notch.mode === "launch" || notch.mode === "info") { if (mouse.y < 46) notch.mode = "rest" }
              else notch.mode = "open"
            }
            // Scroll = volume, 5% per wheel click, like the old Waybar pill: over the
            // resting/peeking notch (the usual OSD shows) and anywhere on the control
            // centre's main page (its volume slider moves). The Wi-Fi/Bluetooth pages
            // and the launcher keep scrolling their lists.
            property real wheelAcc: 0
            onWheel: function(wheel) {
              var ccMain = notch.mode === "open" && ccBody.page === "main"
              if (!ccMain && (notch.mode === "open" || notch.mode === "launch" || notch.mode === "info")) { wheel.accepted = false; return }
              wheelAcc += wheel.angleDelta.y
              var steps = Math.trunc(wheelAcc / 120)   // one notch of a mouse wheel; touchpads add up
              if (steps === 0) return
              wheelAcc -= steps * 120
              if (notch.mode === "peek") notch.mode = "rest"   // let the volume OSD take over the hover
              Quickshell.execDetached(["omarchy-audio-output-volume", (steps > 0 ? "+" : "") + (steps * 5)])
            }
          }


          // Content is clipped to the live shape so nothing ever draws outside it.
          Item {
            id: clipper
            anchors.fill: parent
            clip: true

            // ── Shared elements: one instance each, gliding between three layouts:
            //    rest pill → peek (t) → control-centre header (c), all on the shape's curve.
            //    The header matches peek's clock exactly, so hover → open keeps it still.
            WorkspaceDots {
              id: wsDots
              opacity: 1 - Math.max(notch.osdReveal, notch.notifyReveal)
              size: root.lerp(root.lerp(6, 8, notch.t), 8, notch.c)
              x: root.lerp(root.lerp(16, 23, notch.t), 23, notch.c)
              y: root.lerp(root.lerp(16, 70, notch.t), 23, notch.c) - height / 2
            }

            Label {
              id: timeLabel
              opacity: 1 - Math.max(notch.osdReveal, notch.notifyReveal)
              anchors.horizontalCenter: parent.horizontalCenter
              y: root.lerp(root.lerp(16, 23, notch.t), 23, notch.c) - height / 2
              text: Qt.formatDateTime(clock.date, "HH:mm")
              font.family: root.displayFamily
              font.pixelSize: 22
              font.weight: Font.DemiBold
              font.letterSpacing: -0.3
              scale: root.lerp(root.lerp(13 / 22, 1, notch.t), 1, notch.c)
              renderType: Text.QtRendering   // scales smoothly, no glyph snapping mid-morph
            }

            Row {
              opacity: 1 - Math.max(notch.osdReveal, notch.notifyReveal)
              anchors.right: parent.right
              anchors.rightMargin: root.lerp(root.lerp(16, 22, notch.t), 22, notch.c)
              y: root.lerp(root.lerp(16, 70, notch.t), 23, notch.c) - height / 2
              // Wide bar: tighter inside each icon+text pair, with GroupGap spacers between pairs.
              spacing: root.lerp(root.lerp(8, 9, notch.t), 9, notch.c) - 2 * notch.wideReveal
              StatusIcon {   // Bluetooth: only while a device is connected
                visible: root.btConnected
                text: "󰂱"
                color: root.fg
              }
              Item { width: 8 * notch.wideReveal; height: 1; visible: root.btConnected && root.wifi >= 0 }
              StatusIcon {   // Wi-Fi: only while connected; glyph shows strength
                visible: root.wifi >= 0
                text: ["󰤟", "󰤢", "󰤥", "󰤨"][Math.max(0, Math.min(3, Math.floor(root.wifi / 25)))]
                color: root.fg
              }
              WideExtra {   // wide bar: network name beside the Wi-Fi icon
                visible: root.wifi >= 0 && root.ssid !== ""
                text: root.ssid
                maxW: 76
                k: notch.wideReveal
              }
              Item { width: 8 * notch.wideReveal; height: 1; visible: root.wifi >= 0 }   // gap between pairs
              BatteryPill { anchors.verticalCenter: parent.verticalCenter }
              WideExtra {   // wide bar: battery percentage after the pill, like the Wi-Fi pair
                visible: root.batteryPct >= 0
                text: root.batteryPct + "%"
                maxW: 40
                k: notch.wideReveal
                color: root.batteryPct <= 20 && !root.charging ? root.warn : root.dim
              }
            }

            // ── Wide bar, left: now playing (equalizer + short title), only while music plays. ──
            Row {
              x: wsDots.x + wsDots.width + 12
              y: 16 - height / 2
              height: 20
              spacing: 10
              opacity: notch.wideReveal
              visible: opacity > 0 && !!(root.player && root.player.isPlaying)
              Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 1; height: 12; color: root.faint }
              Row {   // now playing: little equalizer + title · artist
                visible: !!(root.player && root.player.isPlaying)
                anchors.verticalCenter: parent.verticalCenter
                spacing: 7
                Row {
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: 2
                  Repeater {
                    model: 3
                    delegate: Rectangle {
                      required property int index
                      anchors.verticalCenter: parent.verticalCenter
                      width: 2.5; radius: 1.25
                      color: root.accent
                      height: 3
                      SequentialAnimation on height {
                        running: notch.wideReveal > 0 && !!(root.player && root.player.isPlaying)
                        loops: Animation.Infinite
                        alwaysRunToEnd: true
                        NumberAnimation { to: 6 + (index * 5) % 7; duration: 300 + index * 60; easing.type: Easing.InOutSine }
                        NumberAnimation { to: 3; duration: 300 + index * 60; easing.type: Easing.InOutSine }
                      }
                    }
                  }
                }
                Label {
                  anchors.verticalCenter: parent.verticalCenter
                  width: Math.min(implicitWidth, 110)
                  elide: Text.ElideRight
                  text: root.player ? root.player.trackTitle || "" : ""
                  color: root.dim
                  font.pixelSize: 12
                  font.weight: Font.Medium
                }
              }
            }

            // Date hangs off the clock's right edge, so it rides along with it.
            // Shown in both peek and the control-centre header.
            Label {
              x: timeLabel.x + timeLabel.width / 2 + timeLabel.width * timeLabel.scale / 2 + 7
              // Visual baseline of the (scaled, centre-origin) clock.
              y: timeLabel.y + timeLabel.height / 2 + (timeLabel.baselineOffset - timeLabel.height / 2) * timeLabel.scale - baselineOffset
              text: Qt.formatDateTime(clock.date, "ddd, MMM d")
              color: root.dim
              font.pixelSize: 12
              font.weight: Font.Medium
              opacity: Math.max(notch.peekReveal, notch.ccReveal, notch.launchReveal, notch.infoReveal) * (1 - notch.notifyReveal)
              visible: opacity > 0
            }

            // ── Peek-only extras: fade in once the shape can hold them ──
            Item {
              anchors.fill: parent
              opacity: notch.peekReveal
              visible: opacity > 0

              Row {
                x: 22
                y: 15
                height: 22
                spacing: 8
                Image {
                  width: 18; height: 18
                  anchors.verticalCenter: parent.verticalCenter
                  sourceSize: Qt.size(64, 64)
                  smooth: true
                  mipmap: true
                  source: root.activeEntry && root.activeEntry.icon ? Quickshell.iconPath(root.activeEntry.icon, true) : ""
                  visible: status === Image.Ready
                }
                Label {
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.activeName
                  elide: Text.ElideRight
                  width: Math.min(implicitWidth, 140)
                  font.pixelSize: 13
                  font.weight: Font.DemiBold
                }
              }

              Row {
                anchors.right: parent.right
                anchors.rightMargin: 22
                y: 15
                height: 22
                spacing: 6
                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  visible: root.charging
                  text: "\uf0e7"   // bolt
                  color: root.accent
                  font.family: root.iconFont
                  font.pixelSize: 13
                }
                Label {
                  anchors.verticalCenter: parent.verticalCenter
                  visible: root.batteryPct >= 0
                  text: root.batteryPct + "%"
                  color: root.dim
                  font.pixelSize: 12
                  font.weight: Font.Medium
                }
              }

              MediaCard {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 70 - height / 2
                scale: 0.94 + 0.06 * notch.peekReveal
              }
            }

            // ── Control centre: unfolds under the header row ──
            ControlCenter {
              id: ccBody
              ui: root
              active: notch.mode === "open"
              width: root.ccW - 28
              anchors.horizontalCenter: parent.horizontalCenter
              y: 48 + 10 * (1 - notch.ccReveal)
              opacity: notch.ccReveal
              visible: opacity > 0
            }

            // ── OSD meter: icon · bar · value (or icon · message) ──
            Item {
              anchors.fill: parent
              opacity: notch.osdReveal
              visible: opacity > 0
              Text {
                id: osdGlyph
                x: 18
                anchors.verticalCenter: parent.verticalCenter
                text: notch.osdIcon
                color: root.fg
                font.family: root.iconFont
                font.pixelSize: 16
              }
              // Wide bar only: the device / target beside the icon.
              Row {
                id: osdCtx
                visible: root.wide && notch.osdHasProgress && notch.osdContext !== null
                anchors.left: osdGlyph.right
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6
                Label {
                  anchors.verticalCenter: parent.verticalCenter
                  width: Math.min(implicitWidth, 104)
                  elide: Text.ElideRight
                  text: notch.osdContext ? notch.osdContext.name : ""
                  font.pixelSize: 13
                  font.weight: Font.DemiBold
                }
                Rectangle {
                  anchors.verticalCenter: parent.verticalCenter
                  width: subRow.implicitWidth + 14
                  height: 20
                  radius: 10
                  color: root.card
                  Row {
                    id: subRow
                    anchors.centerIn: parent
                    spacing: 4
                    Text {
                      anchors.verticalCenter: parent.verticalCenter
                      text: notch.osdContext ? notch.osdContext.glyph : ""
                      color: root.dim
                      font.family: root.iconFont
                      font.pixelSize: 11
                    }
                    Label {
                      anchors.verticalCenter: parent.verticalCenter
                      text: notch.osdContext ? notch.osdContext.sub : ""
                      color: notch.osdContext && notch.osdContext.sub === "Muted" ? root.warn : root.dim
                      font.pixelSize: 11
                      font.weight: Font.Medium
                    }
                  }
                }
              }
              Rectangle {
                visible: notch.osdHasProgress
                // Fixed start in the wide bar, so the meter lines up whatever the label says.
                anchors.left: osdCtx.visible ? parent.left : osdGlyph.right
                anchors.leftMargin: osdCtx.visible ? Math.max(192, osdCtx.x + osdCtx.width + 16) : 14
                anchors.right: osdValueLabel.left
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                height: root.wide ? 8 : 6
                radius: height / 2
                color: root.faint
                Rectangle {
                  height: parent.height
                  radius: parent.radius
                  width: parent.width * root.clamp01(notch.osdValue)
                  color: root.accent
                  Behavior on width { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                }
              }
              Label {
                id: osdValueLabel
                visible: notch.osdHasProgress
                anchors.right: parent.right
                anchors.rightMargin: 18
                anchors.verticalCenter: parent.verticalCenter
                width: 28
                horizontalAlignment: Text.AlignRight
                text: Math.round(root.clamp01(notch.osdValue) * 100)
                font.pixelSize: 13
                font.weight: Font.DemiBold
              }
              Label {
                id: osdMessage
                visible: !notch.osdHasProgress
                anchors.left: osdGlyph.right
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: notch.osdText
                font.pixelSize: 13
                font.weight: Font.Medium
              }
            }

            // ── Notification banner under the header ──
            Item {
              id: banner
              readonly property var n: notch.note
              // The banner IS the island while it shows: no header above it.
              width: root.peekW - 20
              height: 66
              anchors.horizontalCenter: parent.horizontalCenter
              y: 8 + 6 * (1 - notch.notifyReveal)
              opacity: notch.notifyReveal
              visible: opacity > 0 && n !== null

              Rectangle {
                anchors.fill: parent
                radius: 18
                color: bannerMouse.containsMouse ? root.card : "transparent"
                Behavior on color { ColorAnimation { duration: 140 } }
              }
              MouseArea {
                id: bannerMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { root.invokeNote(banner.n); notch.mode = "rest" }
              }
              Rectangle {
                id: noteIcon
                x: 12
                anchors.verticalCenter: parent.verticalCenter
                width: 42; height: 42; radius: 11
                color: root.faint
                clip: true
                Image {
                  id: noteImage
                  anchors.fill: parent
                  fillMode: Image.PreserveAspectCrop
                  asynchronous: true
                  smooth: true
                  mipmap: true
                  sourceSize: Qt.size(96, 96)
                  source: {
                    var n = banner.n
                    if (!n) return ""
                    // image / appIcon may each be a file path, a URL, or a themed icon name.
                    var img = String(n.image || "")
                    if (img) {
                      if (img.charAt(0) === "/") return "file://" + img
                      if (img.indexOf("://") > 0) return img
                      return Quickshell.iconPath(img, true)
                    }
                    var icon = String(n.appIcon || "")
                    if (!icon) return ""
                    if (icon.indexOf("file://") === 0) return icon
                    if (icon.charAt(0) === "/") return "file://" + icon
                    return Quickshell.iconPath(icon, true)   // themed icon name
                  }
                }
                Text {
                  visible: noteImage.status !== Image.Ready
                  anchors.centerIn: parent
                  text: banner.n && banner.n.glyph ? banner.n.glyph : String.fromCodePoint(0xF009A)
                  color: root.fg
                  font.family: root.iconFont
                  font.pixelSize: 19
                }
              }
              Column {
                anchors.left: noteIcon.right
                anchors.leftMargin: 12
                anchors.right: noteClose.left
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 1
                Label {
                  width: parent.width
                  text: (banner.n ? String(banner.n.app || "Notification") : "")
                        + (root.popups.length > 1 ? "  ·  +" + (root.popups.length - 1) + " more" : "")
                  color: root.dim
                  elide: Text.ElideRight
                  font.pixelSize: 11
                  font.weight: Font.Medium
                }
                Label {
                  width: parent.width
                  text: banner.n ? String(banner.n.summary || "") : ""
                  textFormat: Text.PlainText
                  elide: Text.ElideRight
                  font.pixelSize: 13
                  font.weight: Font.DemiBold
                }
                Label {
                  width: parent.width
                  visible: text !== ""
                  text: banner.n ? String(banner.n.body || "").replace(/<[^>]*>/g, "").replace(/\s+/g, " ") : ""
                  textFormat: Text.PlainText
                  elide: Text.ElideRight
                  color: root.dim
                  font.pixelSize: 12
                }
              }
              // × dismisses without running the action.
              Rectangle {
                id: noteClose
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                width: 26; height: 26; radius: 13
                color: closeMouse.containsMouse ? root.faint : "transparent"
                Behavior on color { ColorAnimation { duration: 120 } }
                Text {
                  anchors.centerIn: parent
                  text: String.fromCodePoint(0xF0156)
                  color: root.dim
                  font.family: root.iconFont
                  font.pixelSize: 14
                }
                MouseArea {
                  id: closeMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: { root.dismissNote(banner.n); notch.mode = "rest" }
                }
              }
            }

            // ── Launcher: same header, search + apps underneath ──
            Launcher {
              id: launcher
              ui: root
              active: notch.mode === "launch"
              width: root.ccW - 28
              anchors.horizontalCenter: parent.horizontalCenter
              y: 48 + 10 * (1 - notch.launchReveal)
              opacity: notch.launchReveal
              visible: opacity > 0
              onCloseRequested: notch.mode = "rest"
            }

            // ── Insights: look-only metrics under the same header (SUPER+U) ──
            Insights {
              id: insights
              ui: root
              active: notch.mode === "info" && notch.infoPage === "insights"
              width: root.ccW - 28
              anchors.horizontalCenter: parent.horizontalCenter
              y: 48 + 10 * (1 - notch.infoReveal)
              opacity: notch.infoPage === "insights" ? notch.infoReveal : 0
              visible: opacity > 0
            }

            // ── Notifications: history cards under the same header (SUPER+N) ──
            NotesPanel {
              id: notesPanel
              ui: root
              active: notch.mode === "info" && notch.infoPage === "notes"
              width: root.ccW - 28
              anchors.horizontalCenter: parent.horizontalCenter
              y: 48 + 10 * (1 - notch.infoReveal)
              opacity: notch.infoPage === "notes" ? notch.infoReveal : 0
              visible: opacity > 0
            }
          }

          Ear { anchors.right: parent.left; mirrored: false; opacity: root.attachedK; visible: opacity > 0 }
          Ear { anchors.left: parent.right; mirrored: true; opacity: root.attachedK; visible: opacity > 0 }
        }
      }
    }
  }

  // ── Pieces ──────────────────────────────────────────────────

  // A black concave corner (0 top-left, 1 top-right, 2 bottom-left, 3 bottom-right).
  // Overlay layer so it also rounds fullscreen apps; empty input mask = click-through.
  component ScreenCorner: PanelWindow {
    id: sc
    property int corner: 0
    implicitWidth: root.screenCornerR
    implicitHeight: root.screenCornerR
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "kashif-corners"   // not matched by the notch blur rule
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {}

    Canvas {
      anchors.fill: parent
      onPaint: {
        var c = getContext("2d")
        var r = root.screenCornerR
        c.reset()
        c.fillStyle = "#000000"
        c.fillRect(0, 0, r, r)
        // Punch out a quarter circle centred on the inner corner.
        c.globalCompositeOperation = "destination-out"
        c.beginPath()
        c.arc(sc.corner % 2 === 0 ? r : 0, sc.corner < 2 ? r : 0, r, 0, 2 * Math.PI)
        c.fill()
      }
    }
  }

  // Invisible click-catcher shown only while the control centre is open.
  component ScrimStrip: PanelWindow {
    id: strip
    property var notchItem
    visible: notchItem.mode === "open" || notchItem.mode === "launch" || notchItem.mode === "info"
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "kashif-scrim"   // not matched by the notch blur rule
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    MouseArea {
      anchors.fill: parent
      onClicked: strip.notchItem.mode = "rest"
    }
  }

  // Text that slides open with the wide bar (width and opacity follow wideReveal).
  component WideExtra: Item {
    id: we
    property alias text: weText.text
    property real maxW: 120
    property real k: 0
    property color color: root.dim
    anchors.verticalCenter: parent.verticalCenter
    width: Math.min(weText.implicitWidth, maxW) * k
    height: weText.implicitHeight
    clip: true
    opacity: k
    Label {
      id: weText
      width: Math.min(implicitWidth, we.maxW)
      elide: Text.ElideRight
      color: we.color
      font.pixelSize: 12
      font.weight: Font.Medium
    }
  }

  component Label: Text {
    color: root.fg
    font.family: root.fontFamily
    font.features: ({ "tnum": 1 })   // tabular digits: the clock doesn't jiggle
    renderType: Text.NativeRendering
  }

  // Concave corner joining the notch to the screen's top edge.
  component Ear: Canvas {
    property bool mirrored: false
    anchors.top: parent.top
    width: root.earR
    height: root.earR
    property color fill: root.surface
    onFillChanged: requestPaint()
    onPaint: {
      var c = getContext("2d")
      var r = root.earR
      c.reset()
      c.fillStyle = fill
      c.beginPath()
      if (mirrored) { c.moveTo(0, 0); c.lineTo(0, r); c.arc(r, r, r, Math.PI, 1.5 * Math.PI, false) }
      else { c.moveTo(r, 0); c.lineTo(r, r); c.arc(0, r, r, 0, 1.5 * Math.PI, true) }
      c.closePath()
      c.fill()
    }
  }

  component WorkspaceDots: Row {
    id: dots
    property real size: 6
    spacing: size * 0.85

    Repeater {
      model: {
        var ids = [1, 2, 3]
        var ws = Hyprland.workspaces.values
        for (var i = 0; i < ws.length; i++) if (ws[i].id > 0 && ids.indexOf(ws[i].id) < 0) ids.push(ws[i].id)
        return ids.sort(function(a, b) { return a - b })
      }

      delegate: Rectangle {
        required property int modelData
        readonly property bool focused: Hyprland.focusedWorkspace !== null && Hyprland.focusedWorkspace.id === modelData
        readonly property bool occupied: {
          var ws = Hyprland.workspaces.values
          for (var i = 0; i < ws.length; i++) if (ws[i].id === modelData) return true
          return false
        }
        // Animated on its own so the size can track the shape frame-by-frame.
        property real stretch: focused ? 1 : 0
        Behavior on stretch { NumberAnimation { duration: 320; easing.type: Easing.OutBack; easing.overshoot: 1.4 } }
        anchors.verticalCenter: parent.verticalCenter
        height: dots.size
        width: dots.size * (1 + 1.75 * stretch)
        radius: height / 2
        color: focused ? root.accent : occupied ? root.dim : root.faint
        Behavior on color { ColorAnimation { duration: 220 } }

        MouseArea {
          anchors.fill: parent
          anchors.margins: -5
          cursorShape: Qt.PointingHandCursor
          onClicked: root.focusWorkspace(parent.modelData)
        }
      }
    }
  }

  component StatusIcon: Text {
    anchors.verticalCenter: parent.verticalCenter
    font.family: root.iconFont
    font.pixelSize: 15
  }

  component BatteryPill: Row {
    spacing: 1.5
    readonly property real level: Math.max(0, root.batteryPct) / 100
    visible: root.batteryPct >= 0
    Rectangle {
      width: 25; height: 12; radius: 4
      color: root.faint
      Rectangle {
        height: parent.height
        width: Math.max(parent.radius * 2, parent.width * parent.parent.level)
        radius: parent.radius
        color: root.batteryPct <= 20 && !root.charging ? root.warn : root.charging ? root.accent : root.fg
        Behavior on width { NumberAnimation { duration: 400 } }
      }
    }
    Rectangle { width: 2; height: 5; radius: 1; color: root.faint; anchors.verticalCenter: parent.verticalCenter }
  }

  component MediaCard: Rectangle {
    id: mediaCard
    readonly property var p: root.player
    width: 270
    height: 42
    radius: 12
    color: cardMouse.containsMouse && p ? root.cardHover : root.card
    border.width: 1
    border.color: root.hairline
    Behavior on color { ColorAnimation { duration: 150 } }

    Rectangle {
      id: art
      visible: mediaCard.p !== null
      x: 6
      anchors.verticalCenter: parent.verticalCenter
      width: 30; height: 30; radius: 7
      color: root.faint
      clip: true
      Image {
        anchors.fill: parent
        fillMode: Image.PreserveAspectCrop
        source: mediaCard.p && mediaCard.p.trackArtUrl ? mediaCard.p.trackArtUrl : ""
        asynchronous: true
        smooth: true
        mipmap: true
      }
    }

    Column {
      visible: mediaCard.p !== null
      anchors.left: art.right
      anchors.leftMargin: 9
      anchors.right: eq.left
      anchors.rightMargin: 12
      anchors.verticalCenter: parent.verticalCenter
      spacing: 1
      Label {
        width: parent.width
        text: mediaCard.p ? (mediaCard.p.trackTitle || "Unknown") : ""
        elide: Text.ElideRight
        font.pixelSize: 12
        font.weight: Font.DemiBold
      }
      Label {
        width: parent.width
        text: mediaCard.p ? (mediaCard.p.trackArtist || "") : ""
        color: root.dim
        elide: Text.ElideRight
        font.pixelSize: 11
      }
    }

    // Little equalizer: dances while playing, settles when paused.
    Row {
      id: eq
      visible: mediaCard.p !== null
      anchors.right: parent.right
      anchors.rightMargin: 13
      anchors.verticalCenter: parent.verticalCenter
      spacing: 2.5
      Repeater {
        model: 5
        delegate: Rectangle {
          required property int index
          anchors.verticalCenter: parent.verticalCenter
          width: 2.5; radius: 1.25
          color: root.accent
          height: 3
          SequentialAnimation on height {
            running: mediaCard.p !== null && mediaCard.p.isPlaying
            loops: Animation.Infinite
            alwaysRunToEnd: true
            NumberAnimation { to: 5 + (index * 7) % 11; duration: 280 + index * 45; easing.type: Easing.InOutSine }
            NumberAnimation { to: 3; duration: 280 + index * 45; easing.type: Easing.InOutSine }
          }
        }
      }
    }

    Label {
      visible: mediaCard.p === null
      anchors.centerIn: parent
      text: Qt.formatDateTime(clock.date, "dddd, d MMMM")
      color: root.dim
      font.pixelSize: 12
    }

    MouseArea {
      id: cardMouse
      anchors.fill: parent
      hoverEnabled: true
      enabled: mediaCard.p !== null
      cursorShape: Qt.PointingHandCursor
      onClicked: mediaCard.p.togglePlaying()
    }
  }
}
