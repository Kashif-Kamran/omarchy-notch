import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import QtQuick

// Insights: a look-only panel that unfolds out of the notch (SUPER+U).
// Nothing in here takes clicks. A 2×2 grid of compact meters:
// Claude session/week limits on top, CPU/RAM underneath.
Item {
  id: ins

  required property var ui
  // True while open: refreshes on open and every minute while showing.
  property bool active: false

  readonly property int gap: 10
  readonly property int radius: 14
  readonly property color claude: "#d97757"   // Claude's clay orange, marks its group

  property var usage: null
  property date now: new Date()

  implicitHeight: column.height

  // ── Claude limits (`omarchy-agent-usage-claude`, the agents panel's source) ──
  Process {
    id: claudeProbe
    command: ["omarchy-agent-usage-claude", "--limits-only"]
    stdout: StdioCollector {
      onStreamFinished: { try { ins.usage = JSON.parse(text) } catch (e) {} }   // keep the last good record
    }
  }
  function refresh() {
    now = new Date()
    if (!claudeProbe.running) claudeProbe.running = true
  }
  Component.onCompleted: refresh()   // warm, so the first open already has numbers
  onActiveChanged: if (active) refresh()
  Timer { interval: 60000; repeat: true; running: ins.active; onTriggered: ins.refresh() }
  Timer { interval: 15000; repeat: true; running: ins.active; onTriggered: ins.now = new Date() }

  function limit(i) { return usage && usage.limits ? usage.limits[i] || null : null }
  function resetText(iso) {
    if (!iso) return ""
    var d = new Date(iso), ms = d - now
    if (ms <= 0) return "now"
    var m = Math.round(ms / 60000)
    if (m < 60) return "↻ " + m + "m"
    if (m < 24 * 60) return "↻ " + Math.floor(m / 60) + "h " + (m % 60) + "m"
    return "↻ " + Qt.formatDateTime(d, "ddd HH:mm")
  }
  // How far through its window a limit is (0..1), for the pace tick.
  function windowElapsed(iso, hours) {
    if (!iso) return -1
    var left = (new Date(iso) - now) / 3600000
    return Math.max(0, Math.min(1, 1 - left / hours))
  }

  // ── Batteries (UPower) ──
  function batteryGlyph(t) {
    switch (t) {
      case UPowerDeviceType.Headset:
      case UPowerDeviceType.Headphones:  return "\u{F02CB}"
      case UPowerDeviceType.Speakers:    return "\u{F04C3}"
      case UPowerDeviceType.Mouse:       return "\u{F037D}"
      case UPowerDeviceType.Keyboard:    return "\u{F030C}"
      case UPowerDeviceType.GamingInput: return "\u{F0296}"
      case UPowerDeviceType.Phone:       return "\u{F011C}"
      case UPowerDeviceType.Battery:     return "\u{F0322}"   // laptop
      default:                           return "\u{F00AF}"   // bluetooth
    }
  }
  function hm(s) { var m = Math.round(s / 60); return m < 60 ? m + "m" : Math.floor(m / 60) + "h " + (m % 60) + "m" }
  function batteryState(d) {
    switch (d.state) {
      case UPowerDeviceState.Charging:      return d.timeToFull > 0 ? "Charging " + hm(d.timeToFull) : "Charging"
      case UPowerDeviceState.FullyCharged:  return "Full"
      case UPowerDeviceState.Discharging:   return d.timeToEmpty > 0 ? hm(d.timeToEmpty) + " left" : "On battery"
      case UPowerDeviceState.PendingCharge: return "Not charging"
      default:                              return ""
    }
  }

  // ── System (CPU from /proc/stat deltas, RAM from /proc/meminfo) ──
  property real cpu: -1
  property real ram: -1
  property real ramUsedGb: 0
  property real ramTotalGb: 0
  property var cpuPrev: null
  Process {
    id: sysProbe
    command: ["sh", "-c", "head -1 /proc/stat; grep -E '^(MemTotal|MemAvailable):' /proc/meminfo"]
    stdout: StdioCollector {
      onStreamFinished: {
        var l = text.trim().split("\n")
        var f = l[0].trim().split(/\s+/).slice(1).map(Number)
        var idle = f[3] + f[4], total = f.reduce(function (a, b) { return a + b }, 0)
        if (ins.cpuPrev && total > ins.cpuPrev.total)
          ins.cpu = 1 - (idle - ins.cpuPrev.idle) / (total - ins.cpuPrev.total)
        ins.cpuPrev = { idle: idle, total: total }
        var memTotal = Number(l[1].split(/\s+/)[1]), memAvail = Number(l[2].split(/\s+/)[1])
        ins.ram = 1 - memAvail / memTotal
        ins.ramTotalGb = memTotal / 1048576
        ins.ramUsedGb = (memTotal - memAvail) / 1048576
      }
    }
  }
  Timer {
    interval: 2000; repeat: true; triggeredOnStart: true; running: ins.active
    onTriggered: if (!sysProbe.running) sysProbe.running = true
  }

  // Three small cards (batteries · system · Claude), one thin row per metric.
  Column {
    id: column
    width: parent.width
    spacing: 8

    StatCard {
      // Laptop plus connected Bluetooth/USB devices (UPower).
      Repeater {
        model: UPower.devices
        Stat {
          required property var modelData
          readonly property var d: modelData
          visible: d.isPresent && d.type !== UPowerDeviceType.LinePower
          invert: true
          glyph: ins.batteryGlyph(d.type)
          title: d.isLaptopBattery ? "Laptop" : (d.model || UPowerDeviceType.toString(d.type))
          pct: d.percentage
          sub: ins.batteryState(d)
        }
      }
    }
    StatCard {
      Stat { glyph: "\u{F0EE0}"; title: "CPU"; pct: ins.cpu }
      Stat {
        glyph: "\u{F035B}"; title: "Memory"; pct: ins.ram
        sub: ins.ram < 0 ? "" : ins.ramUsedGb.toFixed(1) + "/" + Math.round(ins.ramTotalGb) + " GB"
      }
    }
    StatCard {
      Stat {
        glyph: "✻"; glyphColor: ins.claude; glyphFont: ins.ui.fontFamily; tint: ins.claude
        title: "Session"; lim: ins.limit(0); hours: 5
        pct: lim ? lim.percent : -1
        sub: lim ? ins.resetText(lim.resetsAt) : "No data"
      }
      Stat {
        glyph: "✻"; glyphColor: ins.claude; glyphFont: ins.ui.fontFamily; tint: ins.claude
        title: "Week"; lim: ins.limit(1); hours: 168
        pct: lim ? lim.percent : -1
        sub: lim ? ins.resetText(lim.resetsAt) : "No data"
      }
    }
  }

  // ── Pieces ──
  component StatCard: Rectangle {
    default property alias cells: inner.data
    width: parent.width
    height: inner.implicitHeight + 8
    radius: ins.radius
    color: ins.ui.card
    Flow { id: inner; x: 12; y: 4; width: parent.width - 24; spacing: 0 }
  }

  // One tile, two per row: small label on top, big value with its detail beside it.
  // Both columns left-aligned; a hairline splits them. The value turns amber / red
  // as it gets bad (low for batteries, high otherwise).
  component Stat: Item {
    id: m
    property string title
    property string sub
    property string glyph
    property color glyphColor: ins.ui.dim
    property string glyphFont: ins.ui.iconFont
    property real pct: -1          // 0..1, or -1 for no data
    property var lim: null         // kept for callers; unused here
    property real hours: 0
    property bool invert: false    // batteries: low is the bad end
    property color tint: ins.ui.accent
    readonly property real v: Math.max(0, Math.min(1, pct))
    readonly property real load: invert ? 1 - v : v
    readonly property color valueColor: pct < 0 ? ins.ui.dim : load >= 0.85 ? ins.ui.warn : load >= 0.6 ? "#e8b04b" : ins.ui.fg
    readonly property bool rightCol: x > 1
    readonly property int pad: rightCol ? 16 : 4
    width: parent.width / 2
    height: visible ? 46 : 0

    Rectangle {   // column divider
      visible: m.rightCol
      x: 0; y: 9
      width: 1; height: parent.height - 18
      color: ins.ui.hairline
    }
    Row {
      x: m.pad; y: 7
      width: parent.width - m.pad - 8
      spacing: 6
      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: m.glyph
        color: m.glyphColor
        font { family: m.glyphFont; pixelSize: 11 }
      }
      Text {
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width - 20
        text: m.title
        elide: Text.ElideRight
        color: ins.ui.dim
        font { family: ins.ui.fontFamily; pixelSize: 11; weight: Font.Medium }
      }
    }
    Text {
      id: value
      x: m.pad; y: 21
      text: m.pct < 0 ? "—" : Math.round(m.v * 100) + "%"
      color: m.valueColor
      font { family: ins.ui.displayFamily; pixelSize: 17; weight: Font.DemiBold; features: ({ "tnum": 1 }) }
    }
    Text {
      anchors.left: value.right
      anchors.leftMargin: 8
      anchors.baseline: value.baseline
      width: parent.width - x - 8
      text: m.sub
      elide: Text.ElideRight
      color: ins.ui.dim
      font { family: ins.ui.fontFamily; pixelSize: 10; features: ({ "tnum": 1 }) }
    }
  }
}
