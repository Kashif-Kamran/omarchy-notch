import Quickshell
import Quickshell.Io
import QtQuick

// Notification history panel (SUPER+N), unfolding out of the notch like Insights.
// Reads Omarchy's history (one JSON file per notification). Each card: app icon,
// app · time, title, body with clickable links; click a long one to expand it,
// click a card with an action to run it, × removes it from history.
Item {
  id: np

  required property var ui
  property bool active: false

  property int maxListH: 430
  readonly property string historyDir: ui.home + "/.local/state/omarchy/notifications/history"

  property var notes: []
  property var expanded: ({})
  property string openGroup: ""   // the one app whose deck is fanned out (accordion)
  // notes grouped by app, in order of each app's newest notification
  readonly property var groups: {
    var by = {}, out = []
    notes.forEach(function(n) {
      var k = n.app || "Notification"
      if (!by[k]) { by[k] = { app: k, items: [] }; out.push(by[k]) }
      by[k].items.push(n)
    })
    return out
  }   // file → true while that card shows its full body

  implicitHeight: 30 + (notes.length === 0 ? 76 : Math.min(list.contentHeight, maxListH))
  Behavior on implicitHeight { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

  // "<file>\t<json>" per notification.
  Process {
    id: probe
    running: true
    command: ["sh", "-c", "cd \"$1\" 2>/dev/null || exit 0; for f in *.json; do [ -e \"$f\" ] || continue; printf '%s\\t' \"$f\"; tr -d '\\n' < \"$f\"; echo; done", "sh", np.historyDir]
    stdout: StdioCollector {
      onStreamFinished: {
        var out = []
        text.split("\n").forEach(function(line) {
          var tab = line.indexOf("\t")
          if (tab < 0) return
          try { var n = JSON.parse(line.slice(tab + 1)); n.file = line.slice(0, tab); out.push(n) } catch (e) {}
        })
        out.sort(function(a, b) { return Number(b.timestamp) - Number(a.timestamp) })
        var same = out.length === np.notes.length && out.every(function(n, i) { return n.file === np.notes[i].file })
        if (!same) np.notes = out   // unchanged → keep the list as is (no rebuild)
      }
    }
  }
  FileView {
    path: np.historyDir
    watchChanges: true
    printErrors: false
    onFileChanged: probe.running = true
  }
  onActiveChanged: if (active) { probe.running = true; expanded = ({}); openGroup = "" }
  property date now: new Date()
  Timer { interval: 30000; repeat: true; running: np.active; onTriggered: np.now = new Date() }

  function ago(ts) {
    var m = Math.floor((now - Number(ts)) / 60000)
    if (m < 1) return "now"
    if (m < 60) return m + "m ago"
    var h = Math.floor(m / 60)
    return h < 24 ? h + "h ago" : Qt.formatDateTime(new Date(Number(ts)), "ddd HH:mm")
  }
  // Removing parks the files in undoDir for a few seconds, so Undo can put them back.
  readonly property string undoDir: ui.home + "/.local/state/omarchy/notifications/undo"
  property var undoFiles: []
  Timer { id: undoTimer; interval: 7000; onTriggered: np.purgeUndo() }
  function park(list) {
    purgeUndo()
    var names = list.map(function(n) { return n.file })
    Quickshell.execDetached(["sh", "-c", 'd=$1; h=$2; shift 2; mkdir -p "$d" && cd "$h" && mv -f -- "$@" "$d"/',
                             "sh", undoDir, historyDir].concat(names))
    notes = notes.filter(function(x) { return names.indexOf(x.file) < 0 })
    undoFiles = names
    undoTimer.restart()
  }
  function undo() {
    if (!undoFiles.length) return
    undoTimer.stop()
    Quickshell.execDetached(["sh", "-c", 'd=$1; h=$2; shift 2; cd "$d" && mv -f -- "$@" "$h"/',
                             "sh", undoDir, historyDir].concat(undoFiles))
    undoFiles = []   // the history watcher reloads the restored cards
  }
  function purgeUndo() {
    if (undoFiles.length)
      Quickshell.execDetached(["sh", "-c", 'cd "$1" && shift && rm -f -- "$@"', "sh", undoDir].concat(undoFiles))
    undoFiles = []
  }
  function remove(n) { park([n]) }
  function removeGroup(g) { park(g.items) }
  // A colour per app, handed out in order of appearance so the groups on screen
  // never share one (up to 8 apps); an app keeps its colour until the shell restarts.
  readonly property var palette: ["#7aa2f7", "#e0af68", "#9ece6a", "#f7768e", "#bb9af7", "#7dcfff", "#ff9e64", "#73daca"]
  property var colorMap: ({})   // mutated in place (no change signal): app → palette index
  function appColor(app) {
    var k = String(app || "")
    if (!(k in colorMap)) colorMap[k] = Object.keys(colorMap).length % palette.length
    return palette[colorMap[k]]
  }
  function tint(c, a) { var q = Qt.color(c); return Qt.rgba(q.r, q.g, q.b, a) }
  function toggleGroup(app) { openGroup = openGroup === app ? "" : app }
  function clearAll() {
    Quickshell.execDetached(["omarchy-shell", "notifications", "clear"])
    notes = []
  }
  // Plain text → rich text with clickable links. Existing markup is dropped first,
  // then everything is escaped, so only our own <a>/<br> tags survive.
  function linkify(s, oneParagraph) {
    s = String(s || "").replace(/<[^>]*>/g, "")
    if (oneParagraph) s = s.replace(/\s*\n+\s*/g, " ")
      .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    s = s.replace(/\b((?:https?:\/\/|www\.)[^\s<]+[^\s<.,;:!?)\]'"])/g, function(u) {
      var href = u.indexOf("www.") === 0 ? "https://" + u : u
      return "<a href=\"" + href.replace(/"/g, "%22") + "\">" + u + "</a>"
    })
    return s.replace(/\n{3,}/g, "\n\n").trim().replace(/\n/g, "<br>")
  }
  function openUrl(u) { Quickshell.execDetached(["xdg-open", u]) }

  // ── Header ──
  Text {
    x: 4; y: 4
    text: "Notifications" + (np.notes.length ? "  " : "")
    color: np.ui.fg
    font { family: np.ui.fontFamily; pixelSize: 13; weight: Font.DemiBold }
    Text {
      anchors.left: parent.right
      anchors.baseline: parent.baseline
      visible: np.notes.length > 0
      text: np.notes.length
      color: np.ui.dim
      font { family: np.ui.fontFamily; pixelSize: 12 }
    }
  }
  Text {
    anchors.right: parent.right
    anchors.rightMargin: 4
    y: 5
    id: clearText
    visible: np.notes.length > 0
    text: "Clear all"
    color: clearMouse.containsMouse ? np.ui.fg : np.ui.accent
    font { family: np.ui.fontFamily; pixelSize: 12; weight: Font.Medium }
    MouseArea {
      id: clearMouse
      anchors.fill: parent
      anchors.margins: -6
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: np.clearAll()
    }
  }

  Rectangle {
    visible: np.undoFiles.length > 0
    anchors.right: clearText.visible ? clearText.left : parent.right
    anchors.rightMargin: clearText.visible ? 12 : 4
    y: 1
    height: 22; radius: 11
    width: undoLbl.implicitWidth + 22
    color: undoMouse.containsMouse ? Qt.rgba(np.ui.accent.r, np.ui.accent.g, np.ui.accent.b, 0.3)
                                   : Qt.rgba(np.ui.accent.r, np.ui.accent.g, np.ui.accent.b, 0.18)
    Text {
      id: undoLbl
      anchors.centerIn: parent
      text: "\u21B6 Undo" + (np.undoFiles.length > 1 ? " " + np.undoFiles.length : "")
      color: np.ui.accent
      font { family: np.ui.fontFamily; pixelSize: 11; weight: Font.DemiBold }
    }
    MouseArea {
      id: undoMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: np.undo()
    }
  }

  // ── Empty state ──
  Rectangle {
    visible: np.notes.length === 0
    y: 30
    width: parent.width; height: 68
    radius: 18
    color: np.ui.card
    Row {
      anchors.centerIn: parent
      spacing: 8
      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: "\u{F009C}"   // bell-outline
        color: np.ui.dim
        font { family: np.ui.iconFont; pixelSize: 15 }
      }
      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: "No notifications"
        color: np.ui.dim
        font { family: np.ui.fontFamily; pixelSize: 12 }
      }
    }
  }

  // ── Groups: one stack per app, newest app first ──
  // Several from one app sit as a deck (newest on top, edges of the rest peeking
  // under it); clicking the deck fans it out, "Show less" folds it back.
  ListView {
    id: list
    visible: np.notes.length > 0
    y: 30
    width: parent.width
    height: Math.min(contentHeight, np.maxListH)
    clip: true
    spacing: 10
    model: np.groups
    boundsBehavior: Flickable.StopAtBounds

    delegate: Item {
      id: grp
      required property var modelData
      readonly property var g: modelData
      readonly property bool many: g.items.length > 1
      readonly property bool isOpen: many && np.openGroup === g.app
      readonly property bool deck: many && !isOpen
      width: ListView.view.width
      readonly property color hue: np.appColor(g.app)
      height: stack.height + (deck ? (g.items.length > 2 ? 12 : 6) : 0) + (isOpen ? 16 : 0)
      Rectangle {   // container around a fanned-out group
        anchors.fill: parent
        visible: grp.isOpen
        radius: 20
        color: np.tint(grp.hue, 0.07)
        border.width: 1
        border.color: np.tint(grp.hue, 0.45)
      }
      clip: true   // reveals / hides cards as the height animates (roll open / closed)
      Behavior on height { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
      // Whole group fades + slides out on "Clear".
      function clearAnimated() { grpLeave.start() }
      ParallelAnimation {
        id: grpLeave
        NumberAnimation { target: grp; property: "opacity"; to: 0; duration: 200 }
        NumberAnimation { target: stack; property: "x"; to: grp.width * 0.5; duration: 200; easing.type: Easing.InCubic }
        onFinished: np.removeGroup(grp.g)
      }

      // Deck edges: strips clipped to just below the top card, so nothing
      // shows through its translucent fill.
      Item {
        visible: grp.deck
        y: stack.y + stack.height; width: parent.width; height: 6
        clip: true
        Rectangle { x: 8; y: -30; width: parent.width - 16; height: 36; radius: 14; color: np.ui.card; opacity: 0.8 }
      }
      Item {
        visible: grp.deck && grp.g.items.length > 2
        y: stack.y + stack.height + 6; width: parent.width; height: 6
        clip: true
        Rectangle { x: 18; y: -30; width: parent.width - 36; height: 36; radius: 12; color: np.ui.card; opacity: 0.5 }
      }

      Column {
        id: stack
        x: grp.isOpen ? 8 : 0
        y: grp.isOpen ? 8 : 0
        width: parent.width - 2 * x
        spacing: 8

        // Header of a fanned-out group: app · count, Clear, Show less.
        Item {
          visible: grp.isOpen
          width: parent.width; height: visible ? 18 : 0
          Text {
            x: 4
            anchors.verticalCenter: parent.verticalCenter
            text: "\u25CF  " + grp.g.app + "  " + grp.g.items.length
            color: grp.hue
            font { family: np.ui.fontFamily; pixelSize: 11; weight: Font.DemiBold }
          }
          Row {
            anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
            spacing: 14
            HeaderLink { text: "Clear"; onClicked: grp.clearAnimated() }
            HeaderLink { text: "Show less"; onClicked: np.toggleGroup(grp.g.app) }
          }
        }

        Repeater {
          model: grp.isOpen ? grp.g.items : [grp.g.items[0]]
          NoteCard {
            stackCount: grp.deck ? grp.g.items.length : 1
            onExpandRequested: np.toggleGroup(grp.g.app)
            onDismissGroupRequested: grp.clearAnimated()
          }
        }
      }
    }
  }

  component HeaderLink: Text {
    signal clicked()
    color: hl.containsMouse ? np.ui.fg : np.ui.accent
    font { family: np.ui.fontFamily; pixelSize: 11; weight: Font.Medium }
    MouseArea {
      id: hl
      anchors.fill: parent; anchors.margins: -5
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: parent.clicked()
    }
  }

  // One notification card. In a deck (stackCount > 1) a click fans the group
  // out instead of running the action, and × clears the whole group.
  component NoteCard: Rectangle {
    id: card
    property int stackCount: 1
    readonly property bool stacked: stackCount > 1
    signal expandRequested()
    signal dismissGroupRequested()
    // Dismiss: slide right + fade, then the gap closes, then it's removed (undoable).
    property real shrink: 1
    function dismiss() { if (!leave.running) leave.start() }
    SequentialAnimation {
      id: leave
      ParallelAnimation {
        NumberAnimation { target: card; property: "x"; to: card.width * 0.6; duration: 220; easing.type: Easing.InCubic }
        NumberAnimation { target: card; property: "opacity"; to: 0; duration: 200 }
      }
      NumberAnimation { target: card; property: "shrink"; to: 0; duration: 180; easing.type: Easing.OutCubic }
      ScriptAction { script: card.stacked ? card.dismissGroupRequested() : np.remove(card.modelData) }
    }
    required property var modelData
    readonly property bool open: !!np.expanded[modelData.file]
    // Collapsed: one flowing paragraph (no blank lines eating the 3-line preview).
    readonly property string bodyHtml: np.linkify(modelData.body, !open)
    readonly property bool hasAction: !!modelData.execArgv
    readonly property bool urgent: String(modelData.urgency) === "2"
    width: parent ? parent.width : 0
    height: (content.height + 24) * shrink
    radius: 16
    color: cardMouse.containsMouse ? Qt.lighter(np.ui.card, 1.25) : np.ui.card
    border.width: 1
    border.color: urgent ? np.ui.warn : np.tint(np.ui.fg, 0.14)
    Behavior on color { ColorAnimation { duration: 120 } }

    // Card click: run the notification's action, else expand / collapse the text.
    // Declared first so links and × win their own clicks.
    MouseArea {
      id: cardMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: {
        if (card.stacked) { card.expandRequested(); return }
        if (card.hasAction) {
          try { var argv = JSON.parse(card.modelData.execArgv); if (argv && argv.length) Quickshell.execDetached(argv) } catch (e) {}
        }
        card.dismiss()   // vanishes; Undo in the header brings it back
      }
    }

    // App icon (theme icon, else the app's initial).
    Rectangle {
      id: badge
      x: 12; y: 12
      width: 30; height: 30; radius: 9
      color: np.tint(np.appColor(card.modelData.app), 0.22)
      Image {
        id: appIcon
        anchors.centerIn: parent
        width: 22; height: 22
        sourceSize: Qt.size(44, 44)
        fillMode: Image.PreserveAspectFit
        smooth: true
        // image / appIcon: a file path, a URL, or a themed icon name (as in the banner).
        source: {
          var v = String(card.modelData.image || card.modelData.appIcon || "")
          if (!v) return ""
          if (v.charAt(0) === "/") return "file://" + v
          if (v.indexOf("://") > 0) return v
          return Quickshell.iconPath(v, true)
        }
        visible: status === Image.Ready
      }
      Text {
        anchors.centerIn: parent
        visible: !appIcon.visible
        text: String(card.modelData.app || "?").charAt(0).toUpperCase()
        color: np.appColor(card.modelData.app)
        font { family: np.ui.fontFamily; pixelSize: 13; weight: Font.DemiBold }
      }
    }

    Column {
      id: content
      x: 54; y: 12
      width: parent.width - 54 - 34
      spacing: 3

      // App · time
      Text {
        width: parent.width
        text: (card.modelData.app || "Notification") + "  ·  " + np.ago(card.modelData.timestamp)
              + (card.stacked ? "  ·  +" + (card.stackCount - 1) + " more" : "")
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: np.ui.dim
        font { family: np.ui.fontFamily; pixelSize: 11; weight: Font.Medium }
      }
      // Title: up to two lines.
      Text {
        width: parent.width
        visible: text !== ""
        text: card.modelData.summary || ""
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        maximumLineCount: card.open ? 6 : 2
        elide: Text.ElideRight
        color: np.ui.fg
        font { family: np.ui.fontFamily; pixelSize: 13; weight: Font.DemiBold }
      }
      // Body: three lines, all of it when expanded; links open in the browser.
      Text {
        id: body
        width: parent.width
        visible: card.bodyHtml !== ""
        text: card.bodyHtml
        textFormat: Text.StyledText
        linkColor: np.ui.accent
        wrapMode: Text.Wrap
        maximumLineCount: card.open ? 40 : 3
        elide: Text.ElideRight
        lineHeight: 1.15
        color: Qt.lighter(np.ui.dim, 1.15)
        font { family: np.ui.fontFamily; pixelSize: 12 }
        onLinkActivated: function(link) { np.openUrl(link) }
        HoverHandler { cursorShape: body.hoveredLink ? Qt.PointingHandCursor : undefined }
      }
      Text {
        visible: body.truncated || card.open
        text: card.open ? "Show less" : "Show more"
        color: np.ui.accent
        font { family: np.ui.fontFamily; pixelSize: 11; weight: Font.Medium }
        MouseArea {
          anchors.fill: parent; anchors.margins: -4
          cursorShape: Qt.PointingHandCursor
          onClicked: { var e = Object.assign({}, np.expanded); e[card.modelData.file] = !card.open; np.expanded = e }
        }
      }
    }

    // × dismiss, on hover.
    Rectangle {
      anchors.right: parent.right
      anchors.rightMargin: 10
      y: 10
      width: 22; height: 22; radius: 11
      color: xMouse.containsMouse ? np.ui.faint : "transparent"
      opacity: card.stacked || cardMouse.containsMouse || xMouse.containsMouse ? 1 : 0   // decks: always shown (clears the whole deck)
      Behavior on opacity { NumberAnimation { duration: 120 } }
      Text {
        anchors.centerIn: parent
        text: "\u{F0156}"   // close
        color: np.ui.dim
        font { family: np.ui.iconFont; pixelSize: 13 }
      }
      MouseArea {
        id: xMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: card.stacked ? card.dismissGroupRequested() : card.dismiss()
      }
    }
  }
}
