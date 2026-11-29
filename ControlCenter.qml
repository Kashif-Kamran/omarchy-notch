import Quickshell
import Quickshell.Io
import Quickshell.Bluetooth
import Quickshell.Services.Pipewire
import QtQuick

// Control centre body that unfolds out of the notch: quick toggles, sound and
// display sliders, notification history. `ui` is the Notch root, which holds
// the theme tokens, so this stays visually in lock-step with the island.
// Its implicitHeight follows the content, and the notch sizes itself to it.
Item {
  id: cc

  required property var ui
  // True while open: status is re-read on open instead of being polled forever.
  property bool active: false

  // One spacing system for the whole panel.
  readonly property int gap: 10
  readonly property int pad: 14
  readonly property int radius: 18

  // The panel follows whichever page is showing; the notch animates to it.
  implicitHeight: page === "main" ? column.implicitHeight
                : shownDetail === "wifi" ? wifiPage.implicitHeight
                : shownDetail === "mic" ? micPage.implicitHeight : btPage.implicitHeight

  function glyph(cp) { return String.fromCodePoint(cp) }
  function run(cmd) { Quickshell.execDetached(["sh", "-c", cmd]) }
  function toggleWifi() {
    run("nmcli radio wifi " + (wifiOn ? "off" : "on"))
    wifiOn = !wifiOn
    reprobe.restart()
    if (wifiOn) netScan.running = true
  }
  function refresh() {
    wifiProbe.running = true
    nightProbe.running = true
    awakeProbe.running = true
    brightProbe.running = true
    jackProbe.running = true
  }
  onActiveChanged: {
    if (active) refresh()
    else page = "main"   // always reopen on the main grid
    syncDiscovery()
  }

  // ── Pages: the main grid, or a Wi-Fi / Bluetooth page that slides in ──
  property string page: "main"
  // Last detail page shown; kept while sliding back so it doesn't blank mid-animation.
  property string shownDetail: "wifi"
  property real pageT: page === "main" ? 0 : 1
  Behavior on pageT { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
  function openPage(p) {
    shownDetail = p
    page = p
    if (p === "wifi") netScan.running = true
  }
  onPageChanged: syncDiscovery()
  // Re-read after a toggle; the commands take a moment to settle.
  Timer { id: reprobe; interval: 450; onTriggered: cc.refresh() }

  // ── Wi-Fi ──
  property bool wifiOn: false
  property string ssid: ""
  Process {
    id: wifiProbe
    command: ["sh", "-c", "nmcli -t -f WIFI radio; nmcli -t -f ACTIVE,SSID dev wifi list --rescan no 2>/dev/null | grep '^yes:' | head -1 | cut -d: -f2-"]
    stdout: StdioCollector {
      onStreamFinished: {
        var lines = text.split("\n")
        cc.wifiOn = (lines[0] || "").trim() === "enabled"
        cc.ssid = (lines[1] || "").replace(/\\:/g, ":").trim()
      }
    }
  }

  // ── Bluetooth ──
  readonly property var adapter: Bluetooth.defaultAdapter
  readonly property bool btOn: adapter ? adapter.enabled : false
  readonly property string btDevice: {
    var ds = Bluetooth.devices ? Bluetooth.devices.values : []
    for (var i = 0; i < ds.length; i++) if (ds[i].connected) return ds[i].name
    return ""
  }

  // ── Focus (Omarchy's Do Not Disturb) ──
  property bool dnd: false
  FileView {
    path: cc.ui.home + "/.local/state/omarchy/notifications.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: { try { cc.dnd = JSON.parse(text()).dnd === true } catch (e) {} }
  }

  // ── Night light / stay awake ──
  property bool night: false
  property bool awake: false
  Process {
    id: nightProbe
    command: ["omarchy", "toggle", "nightlight", "--status"]
    stdout: StdioCollector { onStreamFinished: { try { cc.night = JSON.parse(text).enabled === true } catch (e) {} } }
  }
  Process {
    id: awakeProbe
    command: ["omarchy", "toggle", "idle", "status"]
    stdout: StdioCollector { onStreamFinished: { try { cc.awake = JSON.parse(text).enabled === true } catch (e) {} } }
  }

  // ── Sound ──
  readonly property var sink: Pipewire.defaultAudioSink
  PwObjectTracker { objects: cc.sink ? [cc.sink] : [] }
  readonly property real volume: sink && sink.audio ? sink.audio.volume : 0
  readonly property bool muted: sink && sink.audio ? sink.audio.muted : false
  readonly property string outputName: {
    if (!sink) return ""
    var d = String(sink.nickname || sink.description || "")
    // "Alder Lake PCH-P High Definition Audio Controller Speaker" → "Speaker"
    var m = d.match(/(Speaker|Headphones|HDMI[^,)]*|DisplayPort[^,)]*)$/i)
    return m ? m[1] : d
  }
  function toggleMute() {
    if (sink && sink.audio) sink.audio.muted = !sink.audio.muted
  }
  function setVolume(v) {
    if (!sink || !sink.audio) return
    sink.audio.muted = false
    sink.audio.volume = ui.clamp01(v)
  }

  // ── Microphone ──
  readonly property var source: Pipewire.defaultAudioSource
  PwObjectTracker { objects: cc.source ? [cc.source] : [] }
  readonly property bool micMuted: source && source.audio ? source.audio.muted : false
  // Real capture devices only: no sinks, no app streams, no cameras.
  readonly property var sources: {
    var ns = Pipewire.nodes ? Pipewire.nodes.values : []
    return ns.filter(function(n) {
      if (!n.audio || n.isSink || n.isStream) return false
      // The 3.5 mm jack mic always exists; show it only with a headset plugged in.
      return cc.micKind(n) !== "Headphone jack" || cc.jackPlugged || cc.source === n
    })
  }
  property bool jackPlugged: false
  Process {
    id: jackProbe
    command: ["sh", "-c", "pactl list sources | grep -E 'Mic2:.*availab' | grep -vq 'not available'"]
    onExited: function(code) { cc.jackPlugged = code === 0 }
  }
  // Where the mic physically is, so it's obvious which one is which.
  function micKind(n) {
    var name = String(n && n.name || "")
    if (/^bluez/.test(name)) return "Bluetooth"
    if (/usb/i.test(name)) return "USB"
    if (/Mic2/.test(name)) return "Headphone jack"
    return "Laptop"
  }
  function micGlyph(n) {
    var k = micKind(n)
    return k === "Bluetooth" ? 0xF00AF : k === "Headphone jack" ? 0xF02CB : k === "USB" ? 0xF0553 : 0xF036C
  }
  function micLabel(n) { return n ? String(n.nickname || n.description || n.name) : "None" }
  function setMic(n) { run("omarchy audio input set default " + n.id + " '" + n.name + "'") }
  function toggleMicMute() { if (source && source.audio) source.audio.muted = !source.audio.muted }
  // Mic test: record 4 s from the mic in use, then play it back. The pause lets Bluetooth
  // buds finish switching from mic mode back to music mode; playing mid-switch hangs pw-play. Stage comes from the script's stdout.
  property string micTest: ""   // "" | rec | play
  Process {
    id: micTestProc
    command: ["sh", "-c", "f=$(mktemp --suffix .wav); echo rec; timeout 4 pw-record \"$f\"; sleep 1.5; echo play; timeout 8 pw-play \"$f\"; rm -f \"$f\""]
    stdout: SplitParser { onRead: function(line) { cc.micTest = line.trim() } }
    onExited: cc.micTest = ""
  }

  // ── Display brightness ──
  property real bright: 1
  property real pendingBright: -1
  Process {
    id: brightProbe
    command: ["brightnessctl", "-m"]
    stdout: StdioCollector {
      onStreamFinished: {
        var f = text.trim().split(",")
        if (f.length >= 5 && cc.pendingBright < 0) cc.bright = parseInt(f[2]) / parseInt(f[4])
      }
    }
  }
  // Dragging fires many events; apply at most every 50ms.
  Timer {
    id: brightApply
    interval: 50
    onTriggered: {
      if (cc.pendingBright < 0) return
      cc.run("brightnessctl -q set " + Math.max(1, Math.round(cc.pendingBright * 100)) + "%")
      cc.pendingBright = -1
    }
  }
  function setBright(v) {
    bright = Math.max(0.01, ui.clamp01(v))
    pendingBright = bright
    if (!brightApply.running) brightApply.start()
  }

  // ── Wi-Fi page data ──
  property var networks: []
  property string joining: ""       // SSID being connected
  property string askPassword: ""   // SSID whose password field is open
  property string joinError: ""     // SSID whose last join failed
  Process {
    id: netScan
    command: ["sh", "-c", "nmcli -t -f NAME,TYPE connection show | sed -n 's/:802-11-wireless$//p'; echo @@SPLIT@@; nmcli -t -f IN-USE,SIGNAL,SECURITY,SSID dev wifi list --rescan auto 2>/dev/null"]
    stdout: StdioCollector { onStreamFinished: cc.parseNetworks(text) }
  }
  // Keep the list fresh while the page is open — but not while a password is being
  // typed: a refresh rebuilds the rows, which wiped the field and dropped its focus.
  Timer { interval: 8000; repeat: true; running: cc.active && cc.page === "wifi" && cc.askPassword === ""; onTriggered: netScan.running = true }

  function parseNetworks(text) {
    var parts = text.split("@@SPLIT@@")
    var saved = (parts[0] || "").split("\n").map(function(x) { return x.replace(/\\:/g, ":").trim() }).filter(function(x) { return x })
    var bySsid = {}
    ;(parts[1] || "").split("\n").forEach(function(line) {
      // IN-USE:SIGNAL:SECURITY:SSID — only the SSID (last) can contain escaped colons.
      var f = [], rest = line
      for (var i = 0; i < 3; i++) {
        var k = rest.indexOf(":")
        if (k < 0) return
        f.push(rest.slice(0, k))
        rest = rest.slice(k + 1)
      }
      var ssid = rest.replace(/\\:/g, ":").trim()
      if (!ssid) return
      var n = { ssid: ssid, active: f[0] === "*", signal: parseInt(f[1]) || 0,
                secure: f[2] !== "" && f[2] !== "--", saved: saved.indexOf(ssid) >= 0 }
      var prev = bySsid[ssid]   // one row per SSID: the active or strongest access point
      if (!prev || n.active || (!prev.active && n.signal > prev.signal)) bySsid[ssid] = n
    })
    var list = Object.keys(bySsid).map(function(k) { return bySsid[k] })
    list.sort(function(a, b) {
      if (a.active !== b.active) return a.active ? -1 : 1
      if (a.saved !== b.saved) return a.saved ? -1 : 1
      return b.signal - a.signal
    })
    networks = list
  }

  Process {
    id: joinProc
    property string ssid: ""
    property bool withPassword: false
    onExited: function(code) {
      if (code !== 0) {
        cc.joinError = ssid
        // A failed first join leaves a broken saved profile behind; drop it.
        if (withPassword) cc.run("nmcli connection delete id " + JSON.stringify(ssid))
      } else {
        cc.askPassword = ""
        cc.joinError = ""
      }
      cc.joining = ""
      netScan.running = true
      wifiProbe.running = true
    }
  }
  function joinNetwork(n, password) {
    if (n.active || joinProc.running) return
    if (n.secure && !n.saved && password === undefined) {
      askPassword = askPassword === n.ssid ? "" : n.ssid
      joinError = ""
      return
    }
    joining = n.ssid
    joinError = ""
    joinProc.ssid = n.ssid
    joinProc.withPassword = !!password
    joinProc.command = password ? ["nmcli", "dev", "wifi", "connect", n.ssid, "password", password]
                     : n.saved ? ["nmcli", "connection", "up", "id", n.ssid]
                     : ["nmcli", "dev", "wifi", "connect", n.ssid]
    joinProc.running = true
  }
  function signalGlyph(sig) {
    return sig >= 75 ? 0xF0928 : sig >= 50 ? 0xF0925 : sig >= 25 ? 0xF0922 : 0xF091F
  }

  // ── Bluetooth page data ──
  // Scan only while the Bluetooth page is open.
  function syncDiscovery() {
    if (adapter) adapter.discovering = active && page === "bt" && btOn
  }
  onBtOnChanged: syncDiscovery()
  readonly property var btList: {
    var src = Bluetooth.devices ? Bluetooth.devices.values : []
    var out = []
    for (var i = 0; i < src.length; i++) {
      var d = src[i]
      // Skip nameless devices that only advertise their address.
      if (d.name && d.name.replace(/-/g, ":") !== d.address) out.push(d)
    }
    out.sort(function(a, b) {
      if (a.connected !== b.connected) return a.connected ? -1 : 1
      if (a.paired !== b.paired) return a.paired ? -1 : 1
      return String(a.name).localeCompare(String(b.name))
    })
    return out
  }
  property string btBusy: ""   // address with an action in flight
  Process {
    id: btProc
    onExited: cc.btBusy = ""
  }
  function btAction(d) {
    if (btProc.running) return
    var action = d.connected ? "disconnect" : d.paired ? "connect" : "pair"
    btBusy = d.address
    btProc.command = ["omarchy-bluetooth-device", action, d.address]
    btProc.running = true
  }
  function deviceGlyph(icon) {
    icon = String(icon || "")
    if (/head|audio|speaker/.test(icon)) return 0xF02CB
    if (/phone/.test(icon)) return 0xF011C
    if (/keyboard/.test(icon)) return 0xF030C
    if (/mouse/.test(icon)) return 0xF037D
    if (/computer/.test(icon)) return 0xF0322
    return 0xF00AF
  }

  // ── Layout ──────────────────────────────────────────────────
  Column {
    id: column
    width: parent.width
    spacing: cc.gap
    x: -28 * cc.pageT
    opacity: 1 - cc.pageT
    visible: opacity > 0

    Row {
      spacing: cc.gap
      Tile {
        title: "Wi-Fi"
        sub: !cc.wifiOn ? "Off" : (cc.ssid || "Not connected")
        icon: cc.wifiOn ? 0xF05A9 : 0xF05AA
        on: cc.wifiOn
        hasDetail: true
        onActivated: cc.toggleWifi()
        onOpened: cc.openPage("wifi")
      }
      Tile {
        title: "Focus"
        sub: cc.dnd ? "On" : "Off"
        icon: 0xF0377   // minus-circle (do not disturb)
        on: cc.dnd
        onActivated: { cc.run("omarchy-shell notifications toggleDnd"); cc.dnd = !cc.dnd }
      }
      SquareButton {
        icon: 0xF033E   // lock
        onActivated: cc.run("omarchy-system-lock")
      }
    }

    Row {
      spacing: cc.gap
      Tile {
        title: "Bluetooth"
        sub: !cc.btOn ? "Off" : (cc.btDevice || "On")
        icon: cc.btOn ? 0xF00AF : 0xF00B2
        on: cc.btOn
        hasDetail: true
        onActivated: cc.run("omarchy bluetooth power toggle")
        onOpened: cc.openPage("bt")
      }
      Tile {
        title: "Stay Awake"
        sub: cc.awake ? "On" : "Off"
        icon: 0xF0176   // coffee
        on: cc.awake
        onActivated: { cc.run("omarchy toggle idle"); cc.awake = !cc.awake; reprobe.restart() }
      }
      SquareButton {
        icon: 0xF0594   // night
        on: cc.night
        onActivated: { cc.run("omarchy toggle nightlight"); cc.night = !cc.night; reprobe.restart() }
      }
    }

    // Display + Sound side by side in one card, half the width each.
    Card {
      height: sliders.implicitHeight + cc.pad * 2
      Row {
        id: sliders
        x: cc.pad
        y: cc.pad
        width: parent.width - cc.pad * 2
        spacing: 20

        SliderRow {
          width: (sliders.width - sliders.spacing) / 2
          title: "Display"
          detail: Math.round(cc.bright * 100) + "%"
          icon: 0xF00DF
          value: cc.bright
          onMoved: function(v) { cc.setBright(v) }
        }
        SliderRow {
          width: (sliders.width - sliders.spacing) / 2
          title: "Sound"
          detail: cc.outputName
          detailAction: true
          muteButton: true
          isMuted: cc.muted
          onMuteClicked: cc.toggleMute()
          icon: cc.muted || cc.volume === 0 ? 0xF075F : 0xF057E
          value: cc.muted ? 0 : cc.volume
          onMoved: function(v) { cc.setVolume(v) }
          onDetailClicked: cc.run("omarchy audio output switch")
        }
      }
    }

    // Microphone in use; opens the mic picker page.
    Card {
      height: 52
      color: micMouse.containsMouse ? cc.ui.cardHover : cc.ui.card
      Behavior on color { ColorAnimation { duration: 120 } }
      Text {
        x: cc.pad
        anchors.verticalCenter: parent.verticalCenter
        text: cc.glyph(cc.micMuted ? 0xF036D : cc.micGlyph(cc.source))
        color: cc.micMuted ? cc.ui.warn : cc.ui.fg
        font { family: cc.ui.iconFont; pixelSize: 16 }
      }
      Column {
        x: cc.pad + 30
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width - x - 40
        Text {
          text: "Microphone" + (cc.micMuted ? " · Muted" : "")
          color: cc.ui.fg
          font { family: cc.ui.fontFamily; pixelSize: 13; weight: Font.DemiBold }
        }
        Text {
          width: parent.width
          text: cc.micLabel(cc.source) + (cc.source ? " · " + cc.micKind(cc.source) : "")
          elide: Text.ElideRight
          color: cc.ui.dim
          font { family: cc.ui.fontFamily; pixelSize: 11 }
        }
      }
      Text {
        anchors.right: parent.right
        anchors.rightMargin: cc.pad
        anchors.verticalCenter: parent.verticalCenter
        text: cc.glyph(0xF0142)   // chevron-right
        color: cc.ui.dim
        font { family: cc.ui.iconFont; pixelSize: 16 }
      }
      MouseArea {
        id: micMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: cc.openPage("mic")
      }
    }
  }

  // ── Microphone page: every mic, which is default, click to switch ──
  Column {
    id: micPage
    width: parent.width
    spacing: cc.gap
    x: 28 * (1 - cc.pageT)
    opacity: cc.shownDetail === "mic" ? cc.pageT : 0
    visible: opacity > 0

    PageHeader {
      title: "Microphone"
      on: !cc.micMuted          // switch = mic on/off
      onBack: cc.page = "main"
      onToggled: cc.toggleMicMute()
    }
    Card {
      height: cc.sources.length === 0 ? 56 : cc.sources.length * 52 + 8
      Behavior on height { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
      clip: true

      Text {
        visible: cc.sources.length === 0
        anchors.centerIn: parent
        text: "No microphones found"
        color: cc.ui.dim
        font { family: cc.ui.fontFamily; pixelSize: 12 }
      }

      Column {
        x: 4; y: 4
        width: parent.width - 8
        Repeater {
          model: cc.sources
          delegate: Item {
            id: micRow
            required property var modelData
            required property int index
            readonly property bool isDefault: cc.source === modelData
            width: parent.width
            height: 52

            Rectangle {
              anchors.fill: parent
              radius: 12
              color: rowMouse.containsMouse ? cc.ui.cardHover : "transparent"
              Behavior on color { ColorAnimation { duration: 120 } }
            }
            Rectangle {
              visible: micRow.index > 0
              x: 12; width: parent.width - 24; height: 1
              color: cc.ui.hairline
            }
            Rectangle {
              id: micBadge
              x: 8
              anchors.verticalCenter: parent.verticalCenter
              width: 32; height: 32; radius: 16
              color: micRow.isDefault ? cc.ui.accent : cc.ui.faint
              Behavior on color { ColorAnimation { duration: 200 } }
              Text {
                anchors.centerIn: parent
                text: cc.glyph(cc.micGlyph(micRow.modelData))
                color: micRow.isDefault ? cc.ui.themeBg : cc.ui.fg
                font { family: cc.ui.iconFont; pixelSize: 15 }
              }
            }
            Column {
              anchors.left: micBadge.right
              anchors.leftMargin: 11
              anchors.right: parent.right
              anchors.rightMargin: 36
              anchors.verticalCenter: parent.verticalCenter
              Text {
                width: parent.width
                text: cc.micLabel(micRow.modelData)
                elide: Text.ElideRight
                color: cc.ui.fg
                font { family: cc.ui.fontFamily; pixelSize: 13; weight: micRow.isDefault ? Font.DemiBold : Font.Normal }
              }
              Text {
                width: parent.width
                text: cc.micKind(micRow.modelData) + (micRow.isDefault ? " · In use (default)" : " · Click to use")
                elide: Text.ElideRight
                color: cc.ui.dim
                font { family: cc.ui.fontFamily; pixelSize: 11 }
              }
            }
            Text {
              visible: micRow.isDefault
              anchors.right: parent.right
              anchors.rightMargin: 14
              anchors.verticalCenter: parent.verticalCenter
              text: cc.glyph(0xF012C)   // check
              color: cc.ui.accent
              font { family: cc.ui.iconFont; pixelSize: 16 }
            }
            MouseArea {
              id: rowMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: micRow.isDefault ? Qt.ArrowCursor : Qt.PointingHandCursor
              onClicked: if (!micRow.isDefault) cc.setMic(micRow.modelData)
            }
          }
        }
      }
    }

    // Test button: record 4 s, play it back.
    Card {
      height: 52
      readonly property bool busy: micTestProc.running
      color: cc.micTest === "rec" ? cc.ui.accent : testMouse.containsMouse ? cc.ui.cardHover : cc.ui.card
      Behavior on color { ColorAnimation { duration: 160 } }
      Text {
        id: testIcon
        x: cc.pad
        anchors.verticalCenter: parent.verticalCenter
        text: cc.glyph(cc.micTest === "play" ? 0xF057E : cc.micTest === "rec" ? 0xF044A : 0xF036C)
        color: cc.micTest === "rec" ? cc.ui.themeBg : cc.ui.fg
        font { family: cc.ui.iconFont; pixelSize: 16 }
      }
      Column {
        x: cc.pad + 30
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width - x - cc.pad
        Text {
          text: cc.micTest === "rec" ? "Recording… speak now"
              : cc.micTest === "play" ? "Playing it back…" : "Test microphone"
          color: cc.micTest === "rec" ? cc.ui.themeBg : cc.ui.fg
          font { family: cc.ui.fontFamily; pixelSize: 13; weight: Font.DemiBold }
        }
        Text {
          width: parent.width
          text: cc.micTest === "rec" ? "4 seconds from " + cc.micLabel(cc.source)
              : cc.micTest === "play" ? "This is what others hear"
              : "Records 4 seconds, then plays it back"
          elide: Text.ElideRight
          color: cc.micTest === "rec" ? cc.ui.themeBg : cc.ui.dim
          font { family: cc.ui.fontFamily; pixelSize: 11 }
        }
      }
      MouseArea {
        id: testMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: parent.busy ? Qt.ArrowCursor : Qt.PointingHandCursor
        onClicked: if (!parent.busy) micTestProc.running = true
      }
    }
  }

  // ── Wi-Fi page ──
  Column {
    id: wifiPage
    width: parent.width
    spacing: cc.gap
    x: 28 * (1 - cc.pageT)
    opacity: cc.shownDetail === "wifi" ? cc.pageT : 0
    visible: opacity > 0

    PageHeader {
      title: "Wi-Fi"
      on: cc.wifiOn
      onBack: cc.page = "main"
      onToggled: cc.toggleWifi()
    }
    Card {
      height: !cc.wifiOn || cc.networks.length === 0 ? 56 : Math.min(nets.contentHeight, 6 * 48 + 48) + 8
      Behavior on height { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
      clip: true

      Text {
        visible: !cc.wifiOn || cc.networks.length === 0
        anchors.centerIn: parent
        text: !cc.wifiOn ? "Wi-Fi is off" : "Searching…"
        color: cc.ui.dim
        font { family: cc.ui.fontFamily; pixelSize: 12 }
      }

      ListView {
        id: nets
        visible: cc.wifiOn
        anchors.fill: parent
        anchors.margins: 4
        clip: true
        model: cc.wifiOn ? cc.networks : []
        boundsBehavior: Flickable.StopAtBounds

        delegate: Item {
          id: netRow
          required property var modelData
          required property int index
          readonly property bool asking: cc.askPassword === modelData.ssid
          width: ListView.view.width
          height: asking ? 96 : 48
          Behavior on height { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
          clip: true
          onAskingChanged: if (asking) pw.forceActiveFocus()

          Rectangle {
            width: parent.width; height: 48
            radius: 12
            color: netMouse.containsMouse ? cc.ui.card : "transparent"
            Behavior on color { ColorAnimation { duration: 120 } }
          }
          Rectangle {
            visible: netRow.index > 0
            x: 12; width: parent.width - 24; height: 1
            color: cc.ui.hairline
          }
          Text {
            x: 12; y: 24 - height / 2
            text: cc.glyph(cc.signalGlyph(netRow.modelData.signal))
            color: netRow.modelData.active ? cc.ui.accent : cc.ui.fg
            font { family: cc.ui.iconFont; pixelSize: 16 }
          }
          Column {
            x: 42; y: 24 - height / 2
            width: parent.width - 42 - 40
            Text {
              width: parent.width
              text: netRow.modelData.ssid
              elide: Text.ElideRight
              color: cc.ui.fg
              font { family: cc.ui.fontFamily; pixelSize: 13; weight: netRow.modelData.active ? Font.DemiBold : Font.Normal }
            }
            Text {
              width: parent.width
              visible: text !== ""
              text: cc.joining === netRow.modelData.ssid ? "Connecting…"
                  : cc.joinError === netRow.modelData.ssid ? "Couldn't connect"
                  : netRow.modelData.active ? "Connected"
                  : netRow.modelData.saved ? "Saved" : ""
              color: cc.joinError === netRow.modelData.ssid ? cc.ui.warn : cc.ui.dim
              font { family: cc.ui.fontFamily; pixelSize: 11 }
            }
          }
          Text {
            visible: netRow.modelData.secure
            anchors.right: parent.right
            anchors.rightMargin: 14
            y: 24 - height / 2
            text: cc.glyph(0xF033E)
            color: cc.ui.dim
            font { family: cc.ui.iconFont; pixelSize: 12 }
          }
          MouseArea {
            id: netMouse
            width: parent.width; height: 48
            hoverEnabled: true
            cursorShape: netRow.modelData.active ? Qt.ArrowCursor : Qt.PointingHandCursor
            onClicked: cc.joinNetwork(netRow.modelData)
          }

          // Inline password field for a new secured network.
          Row {
            visible: netRow.asking
            x: 12; y: 52
            spacing: 8
            Rectangle {
              width: netRow.width - 24 - 72 - 8
              height: 36
              radius: 10
              color: cc.ui.faint
              border.width: 1
              border.color: pw.activeFocus ? cc.ui.accent : "transparent"
              TextInput {
                id: pw
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 36   // room for the show/hide eye
                verticalAlignment: TextInput.AlignVCenter
                property bool reveal: false
                echoMode: reveal ? TextInput.Normal : TextInput.Password
                color: cc.ui.fg
                selectionColor: cc.ui.accent
                font { family: cc.ui.fontFamily; pixelSize: 13 }
                clip: true
                onAccepted: if (text) cc.joinNetwork(netRow.modelData, text)
                Keys.onEscapePressed: cc.askPassword = ""
              }
              Text {
                visible: pw.text === ""
                anchors.verticalCenter: parent.verticalCenter
                x: 12
                text: "Password"
                color: cc.ui.dim
                font { family: cc.ui.fontFamily; pixelSize: 13 }
              }
              // Show / hide the password; keeps focus in the field.
              Text {
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                text: cc.glyph(pw.reveal ? 0xF0209 : 0xF0208)
                color: eyeMouse.containsMouse ? cc.ui.fg : cc.ui.dim
                font { family: cc.ui.iconFont; pixelSize: 15 }
                MouseArea {
                  id: eyeMouse
                  anchors.fill: parent
                  anchors.margins: -6
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: { pw.reveal = !pw.reveal; pw.forceActiveFocus() }
                }
              }
            }
            Rectangle {
              width: 72; height: 36; radius: 10
              color: joinMouse.containsMouse ? Qt.lighter(cc.ui.accent, 1.1) : cc.ui.accent
              opacity: pw.text ? 1 : 0.5
              Text {
                anchors.centerIn: parent
                text: "Join"
                color: cc.ui.themeBg
                font { family: cc.ui.fontFamily; pixelSize: 13; weight: Font.DemiBold }
              }
              MouseArea {
                id: joinMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: if (pw.text) cc.joinNetwork(netRow.modelData, pw.text)
              }
            }
          }
        }
      }
    }
  }

  // ── Bluetooth page ──
  Column {
    id: btPage
    width: parent.width
    spacing: cc.gap
    x: 28 * (1 - cc.pageT)
    opacity: cc.shownDetail === "bt" ? cc.pageT : 0
    visible: opacity > 0

    PageHeader {
      title: "Bluetooth"
      on: cc.btOn
      onBack: cc.page = "main"
      onToggled: cc.run("omarchy bluetooth power toggle")
    }
    Card {
      height: !cc.btOn || cc.btList.length === 0 ? 56 : Math.min(cc.btList.length, 6) * 52 + 8
      Behavior on height { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
      clip: true

      Text {
        visible: !cc.btOn || cc.btList.length === 0
        anchors.centerIn: parent
        text: !cc.btOn ? "Bluetooth is off" : "Searching…"
        color: cc.ui.dim
        font { family: cc.ui.fontFamily; pixelSize: 12 }
      }

      ListView {
        visible: cc.btOn
        anchors.fill: parent
        anchors.margins: 4
        clip: true
        model: cc.btOn ? cc.btList : []
        boundsBehavior: Flickable.StopAtBounds

        delegate: Item {
          id: devRow
          required property var modelData
          required property int index
          readonly property bool busy: cc.btBusy === modelData.address
                                       || modelData.state === BluetoothDeviceState.Connecting
                                       || modelData.state === BluetoothDeviceState.Disconnecting
          width: ListView.view.width
          height: 52

          Rectangle {
            anchors.fill: parent
            radius: 12
            color: devMouse.containsMouse ? cc.ui.card : "transparent"
            Behavior on color { ColorAnimation { duration: 120 } }
          }
          Rectangle {
            visible: devRow.index > 0
            x: 12; width: parent.width - 24; height: 1
            color: cc.ui.hairline
          }
          Rectangle {
            id: devBadge
            x: 8
            anchors.verticalCenter: parent.verticalCenter
            width: 32; height: 32; radius: 16
            color: devRow.modelData.connected ? cc.ui.accent : cc.ui.faint
            Behavior on color { ColorAnimation { duration: 200 } }
            Text {
              anchors.centerIn: parent
              text: cc.glyph(cc.deviceGlyph(devRow.modelData.icon))
              color: devRow.modelData.connected ? cc.ui.themeBg : cc.ui.fg
              font { family: cc.ui.iconFont; pixelSize: 15 }
            }
          }
          Column {
            anchors.left: devBadge.right
            anchors.leftMargin: 11
            anchors.right: parent.right
            anchors.rightMargin: 14
            anchors.verticalCenter: parent.verticalCenter
            Text {
              width: parent.width
              text: devRow.modelData.name
              elide: Text.ElideRight
              color: cc.ui.fg
              font { family: cc.ui.fontFamily; pixelSize: 13; weight: devRow.modelData.connected ? Font.DemiBold : Font.Normal }
            }
            Text {
              width: parent.width
              text: devRow.busy ? (devRow.modelData.connected ? "Disconnecting…" : "Connecting…")
                  : devRow.modelData.connected
                    ? "Connected" + (devRow.modelData.batteryAvailable ? " · " + Math.round(devRow.modelData.battery * 100) + "%" : "")
                  : devRow.modelData.paired ? "Not connected" : "Click to pair"
              elide: Text.ElideRight
              color: cc.ui.dim
              font { family: cc.ui.fontFamily; pixelSize: 11 }
            }
          }
          MouseArea {
            id: devMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: cc.btAction(devRow.modelData)
          }
        }
      }
    }
  }

  // ── Pieces ──────────────────────────────────────────────────

  // ‹ back button, page title, on/off switch.
  component PageHeader: Item {
    id: ph
    property string title
    property bool on: false
    signal back()
    signal toggled()

    width: cc.width
    height: 36

    Rectangle {
      id: backBtn
      anchors.verticalCenter: parent.verticalCenter
      width: 32; height: 32; radius: 16
      color: backMouse.containsMouse ? cc.ui.cardHover : cc.ui.card
      border.width: 1
      border.color: cc.ui.hairline
      Behavior on color { ColorAnimation { duration: 120 } }
      Text {
        anchors.centerIn: parent
        text: cc.glyph(0xF0141)
        color: cc.ui.fg
        font { family: cc.ui.iconFont; pixelSize: 16 }
      }
      MouseArea {
        id: backMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: ph.back()
      }
    }
    Text {
      anchors.left: backBtn.right
      anchors.leftMargin: 12
      anchors.verticalCenter: parent.verticalCenter
      text: ph.title
      color: cc.ui.fg
      font { family: cc.ui.fontFamily; pixelSize: 16; weight: Font.DemiBold }
    }
    Switch {
      anchors.right: parent.right
      anchors.rightMargin: 4
      anchors.verticalCenter: parent.verticalCenter
      on: ph.on
      onToggled: ph.toggled()
    }
  }

  component Switch: Rectangle {
    id: sw
    property bool on: false
    signal toggled()

    width: 42; height: 24; radius: 12
    color: sw.on ? cc.ui.accent : cc.ui.faint
    Behavior on color { ColorAnimation { duration: 180 } }
    Rectangle {
      y: 2
      x: sw.on ? sw.width - width - 2 : 2
      width: 20; height: 20; radius: 10
      color: cc.ui.fg
      Behavior on x { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
    }
    MouseArea {
      anchors.fill: parent
      anchors.margins: -6
      cursorShape: Qt.PointingHandCursor
      onClicked: sw.toggled()
    }
  }

  component Card: Rectangle {
    width: cc.width
    radius: cc.radius
    color: cc.ui.card
    border.width: 1
    border.color: cc.ui.hairline
  }

  // Wide toggle: icon badge on the left, title + status on the right.
  component Tile: Rectangle {
    id: tile
    property string title
    property string sub
    property int icon
    property bool on: false
    // With a detail page: the icon badge toggles, the rest of the tile opens the page.
    property bool hasDetail: false
    signal activated()
    signal opened()

    // Two tiles + one square button per row fill the panel width.
    width: (cc.width - cc.gap * 2 - 56) / 2
    height: 56
    radius: cc.radius
    color: tileMouse.pressed ? cc.ui.faint : tileMouse.containsMouse ? cc.ui.cardHover : cc.ui.card
    border.width: 1
    border.color: cc.ui.hairline
    Behavior on color { ColorAnimation { duration: 140 } }
    scale: tileMouse.pressed ? 0.97 : 1
    Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

    Rectangle {
      id: badge
      x: 11
      anchors.verticalCenter: parent.verticalCenter
      width: 34; height: 34; radius: 17
      color: tile.on ? cc.ui.accent : cc.ui.faint
      Behavior on color { ColorAnimation { duration: 200 } }
      Text {
        anchors.centerIn: parent
        text: cc.glyph(tile.icon)
        color: tile.on ? cc.ui.themeBg : cc.ui.fg
        font { family: cc.ui.iconFont; pixelSize: 16 }
        Behavior on color { ColorAnimation { duration: 200 } }
      }
    }
    Column {
      anchors.left: badge.right
      anchors.leftMargin: 11
      anchors.right: parent.right
      anchors.rightMargin: tile.hasDetail ? 30 : 12
      anchors.verticalCenter: parent.verticalCenter
      spacing: 1
      Text {
        width: parent.width
        text: tile.title
        elide: Text.ElideRight
        color: cc.ui.fg
        font { family: cc.ui.fontFamily; pixelSize: 13; weight: Font.DemiBold }
      }
      Text {
        width: parent.width
        text: tile.sub
        elide: Text.ElideRight
        color: cc.ui.dim
        font { family: cc.ui.fontFamily; pixelSize: 11 }
      }
    }
    Text {
      visible: tile.hasDetail
      anchors.right: parent.right
      anchors.rightMargin: 12
      anchors.verticalCenter: parent.verticalCenter
      text: cc.glyph(0xF0142)
      color: tileMouse.containsMouse ? cc.ui.fg : cc.ui.dim
      font { family: cc.ui.iconFont; pixelSize: 14 }
      Behavior on color { ColorAnimation { duration: 120 } }
    }
    MouseArea {
      id: tileMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: tile.hasDetail ? tile.opened() : tile.activated()
    }
    // Declared after the tile's MouseArea so the badge wins its own clicks.
    MouseArea {
      visible: tile.hasDetail
      x: badge.x - 4; y: badge.y - 4
      width: badge.width + 8; height: badge.height + 8
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: tile.activated()
    }
  }

  // Same height and corner radius as the tiles, so each row reads as one strip.
  component SquareButton: Rectangle {
    id: btn
    property int icon
    property bool on: false
    signal activated()

    width: 56; height: 56
    radius: cc.radius
    color: btn.on ? cc.ui.accent : btnMouse.pressed ? cc.ui.faint : btnMouse.containsMouse ? cc.ui.cardHover : cc.ui.card
    border.width: 1
    border.color: cc.ui.hairline
    Behavior on color { ColorAnimation { duration: 140 } }
    scale: btnMouse.pressed ? 0.95 : 1
    Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
    Text {
      anchors.centerIn: parent
      text: cc.glyph(btn.icon)
      color: btn.on ? cc.ui.themeBg : cc.ui.fg
      font { family: cc.ui.iconFont; pixelSize: 17 }
    }
    MouseArea {
      id: btnMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: btn.activated()
    }
  }

  // Title + value on one line, pill slider below with the icon riding in the fill.
  component SliderRow: Column {
    id: row
    property string title
    property string detail
    property bool detailAction: false
    // Small mute toggle beside the title (Sound only).
    property bool muteButton: false
    property bool isMuted: false
    signal muteClicked()
    property int icon
    property real value: 0
    signal moved(real v)
    signal detailClicked()

    spacing: 10

    Item {
      width: parent.width
      height: 16
      Text {
        id: titleText
        anchors.verticalCenter: parent.verticalCenter
        text: row.title
        color: cc.ui.fg
        font { family: cc.ui.fontFamily; pixelSize: 13; weight: Font.DemiBold }
      }
      Rectangle {
        id: muteBtn
        visible: row.muteButton
        anchors.left: titleText.right
        anchors.leftMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        width: 26; height: 20; radius: 10
        color: row.isMuted ? cc.ui.warn : muteMouse.containsMouse ? cc.ui.faint : "transparent"
        border.width: row.isMuted ? 0 : 1
        border.color: cc.ui.faint
        Behavior on color { ColorAnimation { duration: 120 } }
        Text {
          anchors.centerIn: parent
          text: cc.glyph(row.isMuted ? 0xF075F : 0xF057E)
          color: row.isMuted ? cc.ui.themeBg : cc.ui.dim
          font { family: cc.ui.iconFont; pixelSize: 12 }
        }
        MouseArea {
          id: muteMouse
          anchors.fill: parent
          anchors.margins: -4
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: row.muteClicked()
        }
      }
      Text {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: row.detail + (row.detailAction ? "  " + cc.glyph(0xF0142) : "")
        // Long device names truncate instead of running into the title.
        width: Math.min(implicitWidth, parent.width - titleText.width - 10 - (muteBtn.visible ? muteBtn.width + 8 : 0))
        elide: Text.ElideLeft
        horizontalAlignment: Text.AlignRight
        color: detailMouse.containsMouse ? cc.ui.fg : cc.ui.dim
        font { family: cc.ui.fontFamily; pixelSize: 12 }
        Behavior on color { ColorAnimation { duration: 120 } }
        MouseArea {
          id: detailMouse
          enabled: row.detailAction
          anchors.fill: parent
          anchors.margins: -6
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: row.detailClicked()
        }
      }
    }

    Rectangle {
      id: track
      readonly property real knob: height - 6
      width: parent.width
      height: 28
      radius: height / 2
      color: cc.ui.faint

      Rectangle {
        id: fill
        height: parent.height
        // Knob-sized at 0, full track at 1; the knob centre maps linearly between.
        width: track.knob + 6 + (parent.width - track.knob - 6) * cc.ui.clamp01(row.value)
        radius: parent.radius
        color: cc.ui.accent
        // Follows the cursor 1:1 while dragging; glides on click and scroll.
        Behavior on width { enabled: !drag.pressed; NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
      }
      // Knob at the end of the fill: grows on hover, more while dragging.
      Rectangle {
        width: track.knob
        height: track.knob
        radius: width / 2
        anchors.verticalCenter: parent.verticalCenter
        x: fill.width - width - 3
        color: cc.ui.fg
        border.width: 1
        border.color: Qt.rgba(0, 0, 0, 0.15)
        scale: drag.pressed ? 1.12 : drag.containsMouse ? 1.05 : 1
        Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutBack; easing.overshoot: 2 } }
      }
      // Drawn above the knob so it stays readable at low values.
      Text {
        x: 11
        anchors.verticalCenter: parent.verticalCenter
        text: cc.glyph(row.icon)
        color: cc.ui.themeBg
        font { family: cc.ui.iconFont; pixelSize: 15 }
      }
      MouseArea {
        id: drag
        anchors.fill: parent
        anchors.topMargin: -4
        anchors.bottomMargin: -4
        hoverEnabled: true
        preventStealing: true
        cursorShape: pressed ? Qt.ClosedHandCursor : Qt.PointingHandCursor
        // Map so the knob centre lands under the cursor, end to end.
        function setFrom(mx) {
          var k = track.knob
          row.moved(cc.ui.clamp01((mx - k / 2 - 3) / (width - k - 6)))
        }
        onPressed: function(mouse) { setFrom(mouse.x) }
        onPositionChanged: function(mouse) { if (pressed) setFrom(mouse.x) }
        onWheel: function(wheel) { row.moved(cc.ui.clamp01(row.value + (wheel.angleDelta.y > 0 ? 0.05 : -0.05))) }
      }
    }
  }
}
