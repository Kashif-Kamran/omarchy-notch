import Quickshell
import Quickshell.Io
import QtQuick
// Omarchy's own logic, reused so results match the classic launcher and menu:
// AppSearch — fuzzy/acronym app matching; MenuModel — menu JSONC merge,
// `when`/`checked` guards, search scoring, provider rows.
import "file:///usr/share/omarchy/shell/services/AppSearch.js" as AppSearch
import "file:///usr/share/omarchy/shell/plugins/menu/MenuModel.js" as MenuModel

// Two views that unfold out of the notch, at a FIXED height so the island
// never resizes while you type:
//   "apps" (SUPER+SPACE)     — search field + apps.
//   "menu" (SUPER+ALT+SPACE) — search field + the menu as a list: sections,
//                              drill in with ›, back with ‹ / Esc / Backspace;
//                              typing searches the whole menu.
// `ui` is the Notch root (theme tokens).
Item {
  id: lr

  required property var ui
  property bool active: false
  signal closeRequested()

  readonly property int gap: 10
  readonly property int pad: 14
  readonly property int radius: 18
  readonly property int rowH: 44
  readonly property int maxRows: 9   // fits all top-level menu sections without scrolling

  property string view: "apps"      // "apps" | "menu"
  property string menuId: "root"    // menu view: node being shown
  property string startId: "root"   // where this opening started; Esc here closes
  property int current: 0

  // Fixed per view: the list area is always maxRows tall, whatever matches.
  implicitHeight: field.height + gap + listCard.height

  function glyph(cp) { return String.fromCodePoint(cp) }

  // reset("apps") · reset("menu") · reset("menu", "system") for SUPER+ESCAPE.
  function reset(startView, start) {
    view = startView
    search.text = ""
    startId = start || "root"
    menuId = startId
    current = 0
    search.forceActiveFocus()
    if (view === "menu") evaluateGuards()
  }

  // ── Menu data (default + your ~/.config/omarchy/extensions overrides) ──
  property var defaultItems: []
  property var userItems: []
  property var items: ({})
  property var itemOrder: []
  property var whenResults: ({})
  property var checkedResults: ({})

  FileView {
    path: lr.ui.omarchyRoot + "/default/omarchy/omarchy-menu.jsonc"
    watchChanges: true
    onFileChanged: reload()
    onLoaded: { lr.defaultItems = MenuModel.parseMenuJsonc(text()); lr.rebuildMenu() }
  }
  FileView {
    path: lr.ui.home + "/.config/omarchy/extensions/omarchy-menu.jsonc"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: { lr.userItems = MenuModel.parseMenuJsonc(text()); lr.rebuildMenu() }
  }
  function rebuildMenu() {
    var merged = MenuModel.mergeMenuSources(defaultItems, userItems)
    items = merged.items
    itemOrder = merged.itemOrder
  }

  // `when:` hides rows, `checked:` adds ✓ — one bash batch, run on open.
  Process {
    id: guardProc
    property string collected: ""
    stdout: SplitParser { onRead: function(line) { guardProc.collected += line + "\n" } }
    onExited: function(code, status) {
      if (code !== 0 || status !== 0) return
      var w = {}, c = {}
      guardProc.collected.split("\n").forEach(function(line) {
        // "<id>:<w|c>:<0|1>" — ids may contain colons, so parse from the right.
        var m = line.trim().match(/^(.*):([wc]):([01])$/)
        if (!m) return
        if (m[2] === "w") w[m[1]] = m[3] === "1"
        else c[m[1]] = m[3] === "1"
      })
      lr.whenResults = w
      lr.checkedResults = c
    }
  }
  function evaluateGuards() {
    var script = MenuModel.guardScript(items)
    if (!script || guardProc.running) return
    guardProc.collected = ""
    guardProc.command = ["bash", "-lc", script]
    guardProc.running = true
  }

  // Provider submenus (rows generated on the fly), same scripts as Omarchy's menu.
  readonly property var providers: ({
    "fonts": {
      script: "current=$(omarchy-font-current 2>/dev/null); omarchy-font-list 2>/dev/null | while read -r f; do [[ -z $f ]] && continue; printf '%s\\t%s\\t%s\\n' \"$f\" \"$f\" \"$current\"; done",
      icon: "",
      action: function(v) { return "omarchy-font-set " + lr.shellQuote(v) }
    },
    "power-profiles": {
      script: "current=$(powerprofilesctl get 2>/dev/null); omarchy-powerprofiles-list 2>/dev/null | while read -r p; do [[ -z $p ]] && continue; printf '%s\\t%s\\t%s\\n' \"$p\" \"$p\" \"$current\"; done",
      icon: "󰐋",
      action: function(v) { return "omarchy-powerprofiles-set autodetect " + lr.shellQuote(v) }
    }
  })
  function shellQuote(v) { return "'" + String(v).replace(/'/g, "'\\''") + "'" }
  Process {
    id: providerProc
    property string menuId: ""
    property string key: ""
    property string collected: ""
    stdout: SplitParser { onRead: function(line) { providerProc.collected += line + "\n" } }
    onExited: {
      var spec = lr.providers[key]
      var rows = [], taken = {}
      providerProc.collected.split("\n").forEach(function(line) {
        var p = line.split("\t")
        if (!p[0]) return
        var value = p[1] || p[0]
        var id = providerProc.menuId + "." + MenuModel.slugify(value)
        while (taken[id]) id += "-"
        taken[id] = true
        rows.push({ id: id, parent: providerProc.menuId, kind: "action",
                    icon: value === p[2] ? "✓" : spec.icon, iconFont: "", label: p[0], title: "",
                    target: "", description: "", action: spec.action(value), provider: "",
                    aliases: [], when: "", checked: "" })
      })
      var merged = MenuModel.swapProviderRows(lr.items, lr.itemOrder, providerProc.menuId, rows)
      lr.items = merged.items
      lr.itemOrder = merged.itemOrder
    }
  }
  function loadProvider(id) {
    var entry = items[id]
    var spec = entry && entry.provider ? providers[entry.provider] : null
    if (!spec || providerProc.running) return
    providerProc.menuId = id
    providerProc.key = entry.provider
    providerProc.collected = ""
    providerProc.command = ["bash", "-lc", spec.script]
    providerProc.running = true
  }

  function isShown(entry) { return MenuModel.isVisible(items, itemOrder, whenResults, entry) }
  function children(id) {
    var out = []
    for (var i = 0; i < itemOrder.length; i++) {
      var e = items[itemOrder[i]]
      // "apps" has its own view; don't list it in the menu.
      if (e && e.parent === id && e.id !== "apps" && isShown(e)) out.push(e)
    }
    return out
  }
  // ── Rows shown in the list: { kind: "app"|"menu"|"back", entry, label, sub } ──
  readonly property var rows: {
    var q = search.text.trim()
    var out = []
    if (view === "apps") {
      var apps = AppSearch.sortedEntries(DesktopEntries.applications.values || [], q, null)
      for (var a = 0; a < apps.length; a++)
        out.push({ kind: "app", entry: apps[a].entry, label: AppSearch.entryName(apps[a].entry),
                   sub: AppSearch.entrySubtext(apps[a].entry) || String(apps[a].entry.comment || "") })
      return out
    }
    if (q) {
      // Whole-menu search, Omarchy's own ranking (lower = better).
      var scored = []
      for (var j = 0; j < itemOrder.length; j++) {
        var e = items[itemOrder[j]]
        if (!e || e.id === "apps" || e.parent === "apps" || !isShown(e) || !MenuModel.matchesQuery(e, q, true)) continue
        scored.push({ score: MenuModel.searchScore(items, e, q),
                      row: { kind: "menu", entry: e, label: MenuModel.labelFor(e, checkedResults), sub: MenuModel.parentPathFor(items, e.id) } })
      }
      scored.sort(function(x, y) { return x.score - y.score })
      for (var m = 0; m < scored.length; m++) out.push(scored[m].row)
      return out
    }
    if (menuId !== startId) out.push({ kind: "back", label: MenuModel.pathFor(items, menuId), sub: "" })
    var kids = children(menuId)
    for (var k = 0; k < kids.length; k++)
      out.push({ kind: "menu", entry: kids[k], label: MenuModel.labelFor(kids[k], checkedResults), sub: kids[k].description || "" })
    return out
  }
  onRowsChanged: {
    current = rows.length > 1 && rows[0].kind === "back" ? 1 : 0
    // ListView resets its own currentIndex when the model swaps, which breaks
    // the binding; push the selection back once it has settled.
    Qt.callLater(function() { list.currentIndex = lr.current; list.positionViewAtBeginning() })
  }
  onCurrentChanged: list.currentIndex = current

  // ── Actions ──
  function enterMenu(id) {
    var entry = items[id]
    if (entry && entry.kind === "link") id = entry.target
    menuId = id
    search.text = ""
    if (items[id] && items[id].provider) loadProvider(id)
  }
  // Esc / ‹ / Backspace-on-empty: clear the search, else one level up, else close.
  function up() {
    if (view === "menu" && search.text === "" && menuId !== startId) {
      menuId = items[menuId] ? items[menuId].parent : startId
      return
    }
    if (search.text !== "") { search.text = ""; return }
    closeRequested()
  }
  function activate(row) {
    if (!row) return
    if (row.kind === "back") { up(); return }
    if (row.kind === "app") {
      // Same launch path as Omarchy's menu: own scope, ids with spaces work.
      Quickshell.execDetached(["uwsm-app", "--", "gtk-launch", row.entry.id + ".desktop"])
      closeRequested()
      return
    }
    var e = row.entry
    if (e.kind === "action") {
      Quickshell.execDetached(["bash", "-lc", e.action])
      closeRequested()
    } else {
      enterMenu(e.id)
    }
  }
  function move(step) {
    if (rows.length === 0) return
    current = Math.max(0, Math.min(rows.length - 1, current + step))
  }

  // ── Search field ──
  Rectangle {
    id: field
    width: parent.width
    height: 46
    radius: 14
    color: search.activeFocus ? lr.ui.cardHover : lr.ui.card
    border.width: 1
    border.color: lr.ui.hairline
    Behavior on color { ColorAnimation { duration: 200 } }

    Text {
      id: magnifier
      x: lr.pad
      anchors.verticalCenter: parent.verticalCenter
      text: lr.glyph(0xF0349)
      color: search.text ? lr.ui.accent : lr.ui.dim
      font { family: lr.ui.iconFont; pixelSize: 17 }
      Behavior on color { ColorAnimation { duration: 200 } }
    }
    TextInput {
      id: search
      anchors.left: magnifier.right
      anchors.leftMargin: 10
      anchors.right: parent.right
      anchors.rightMargin: lr.pad
      anchors.verticalCenter: parent.verticalCenter
      color: lr.ui.fg
      selectionColor: lr.ui.accent
      selectedTextColor: lr.ui.themeBg
      cursorDelegate: Rectangle {
        width: 2
        radius: 1
        color: lr.ui.accent
        // Soft blink instead of a hard on/off.
        SequentialAnimation on opacity {
          loops: Animation.Infinite
          running: search.activeFocus
          NumberAnimation { to: 0.15; duration: 520; easing.type: Easing.InOutSine }
          NumberAnimation { to: 1; duration: 520; easing.type: Easing.InOutSine }
        }
      }
      font { family: lr.ui.fontFamily; pixelSize: 15 }
      clip: true

      Keys.onDownPressed: lr.move(1)
      Keys.onUpPressed: lr.move(-1)
      Keys.onTabPressed: lr.move(1)
      Keys.onBacktabPressed: lr.move(-1)
      Keys.onReturnPressed: lr.activate(lr.rows[lr.current])
      Keys.onEnterPressed: lr.activate(lr.rows[lr.current])
      Keys.onEscapePressed: lr.up()
      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Backspace && text === "" && lr.view === "menu" && lr.menuId !== lr.startId) {
          lr.up(); event.accepted = true
        }
      }
    }
    Text {
      visible: search.text === ""
      anchors.left: search.left
      anchors.verticalCenter: parent.verticalCenter
      text: lr.view === "apps" ? "Search apps…"
          : lr.startId === "root" ? "Search the menu…"
          : (lr.items[lr.startId] ? lr.items[lr.startId].label : "Menu") + (lr.startId === "root" ? "" : "…")
      color: lr.ui.dim
      font { family: lr.ui.fontFamily; pixelSize: 15 }
    }
  }

  // ── Results: fixed height; rows swap inside it ──
  Rectangle {
    id: listCard
    y: field.height + lr.gap
    width: parent.width
    height: lr.maxRows * lr.rowH + 8
    radius: lr.radius
    color: lr.ui.card
    border.width: 1
    border.color: lr.ui.hairline
    clip: true

    Text {
      opacity: lr.rows.length === 0 ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: 160 } }
      anchors.centerIn: parent
      text: "Nothing matches “" + search.text + "”"
      color: lr.ui.dim
      font { family: lr.ui.fontFamily; pixelSize: 13 }
    }

    ListView {
      id: list
      anchors.fill: parent
      anchors.margins: 4
      clip: true
      model: lr.rows
      currentIndex: lr.current
      boundsBehavior: Flickable.StopAtBounds
      // One highlight that glides between rows.
      highlightFollowsCurrentItem: true
      highlightMoveDuration: 140
      highlightMoveVelocity: -1
      highlightResizeDuration: 0
      highlight: Rectangle {
        radius: 12
        color: lr.ui.cardHover
        Rectangle {
          x: 3
          anchors.verticalCenter: parent.verticalCenter
          width: 3; height: 18; radius: 1.5
          color: lr.ui.accent
        }
      }

      delegate: Item {
        id: row
        required property var modelData
        required property int index
        readonly property bool isMenu: modelData.kind === "menu"
        width: ListView.view.width
        height: lr.rowH

        // App icon image, or the menu entry's glyph in a soft tile.
        Item {
          id: iconBox
          x: 14
          anchors.verticalCenter: parent.verticalCenter
          width: 28; height: 28
          Image {
            visible: row.modelData.kind === "app"
            anchors.fill: parent
            sourceSize: Qt.size(64, 64)
            smooth: true
            mipmap: true
            asynchronous: true
            source: row.modelData.kind === "app" ? Quickshell.iconPath(String(row.modelData.entry.icon || ""), "application-x-executable") : ""
          }
          Rectangle {
            visible: row.modelData.kind !== "app"
            anchors.fill: parent
            radius: 8
            color: lr.ui.faint
            Text {
              anchors.centerIn: parent
              text: row.modelData.kind === "back" ? lr.glyph(0xF0141) : (row.modelData.entry.icon || "")
              color: lr.ui.fg
              font { family: row.isMenu && row.modelData.entry.iconFont ? row.modelData.entry.iconFont : lr.ui.iconFont; pixelSize: 14 }
            }
          }
        }
        Column {
          anchors.left: iconBox.right
          anchors.leftMargin: 12
          anchors.right: chevron.left
          anchors.rightMargin: 8
          anchors.verticalCenter: parent.verticalCenter
          spacing: 1
          Text {
            width: parent.width
            text: row.modelData.label
            elide: Text.ElideRight
            color: row.modelData.kind === "back" ? lr.ui.dim : lr.ui.fg
            font { family: lr.ui.fontFamily; pixelSize: 13; weight: row.modelData.kind === "back" ? Font.Medium : Font.DemiBold }
          }
          Text {
            width: parent.width
            visible: text !== ""
            text: row.modelData.sub
            elide: Text.ElideRight
            color: lr.ui.dim
            font { family: lr.ui.fontFamily; pixelSize: 11 }
          }
        }
        // › on rows that open a submenu.
        Text {
          id: chevron
          anchors.right: parent.right
          anchors.rightMargin: lr.pad
          anchors.verticalCenter: parent.verticalCenter
          visible: row.isMenu && row.modelData.entry.kind !== "action"
          text: lr.glyph(0xF0142)
          color: lr.ui.dim
          font { family: lr.ui.iconFont; pixelSize: 14 }
        }

        MouseArea {
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onEntered: lr.current = row.index
          onClicked: { lr.activate(row.modelData); search.forceActiveFocus() }
        }
      }
    }
  }
}
