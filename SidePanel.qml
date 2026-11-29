import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import QtQuick

// SUPER+A side panel on the right edge: Insights (Claude limits, CPU, RAM) on top,
// notification history underneath. Same key again or Esc closes it.
PanelWindow {
  id: side

  required property var ui
  property bool open: false
  readonly property int panelW: 400
  readonly property int pad: 14

  function toggle() {
    if (!open) {   // open on the focused monitor
      var m = Hyprland.focusedMonitor
      var s = m && Quickshell.screens.find(function(x) { return x.name === m.name })
      if (s) screen = s
    }
    open = !open
  }

  property real reveal: open ? 1 : 0
  Behavior on reveal { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }

  visible: reveal > 0
  anchors { top: true; bottom: true; right: true }
  implicitWidth: panelW + 12
  color: "transparent"
  // Overlay: reserve no space (Quickshell auto-reserves for edge-anchored panels),
  // but still sit below the notch's own reserved strip.
  exclusiveZone: 0
  surfaceFormat.opaque: false
  WlrLayershell.namespace: "kashif-notch"   // reuses the notch blur rule
  WlrLayershell.layer: WlrLayer.Top
  WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

  // Invisible click-catcher over the rest of the screen while open: any click
  // outside the panel slides it away (same idea as the notch's ScrimStrip).
  PanelWindow {
    screen: side.screen
    visible: side.open
    anchors { top: true; bottom: true; left: true }
    implicitWidth: side.screen ? side.screen.width - side.implicitWidth : 0
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "kashif-scrim"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.AllButtons
      onPressed: side.open = false
    }
  }

  Rectangle {
    id: card
    x: 6 + (1 - side.reveal) * (side.panelW + 12)
    y: 6
    width: side.panelW
    height: parent.height - 12
    radius: 28
    color: side.ui.surface
    border.width: 1
    border.color: side.ui.hairline
    focus: true
    Keys.onEscapePressed: side.open = false

    Column {
      x: side.pad; y: side.pad
      width: parent.width - 2 * side.pad
      spacing: 18

      Insights {
        id: insights
        ui: side.ui
        active: side.open
        width: parent.width
      }
      NotesPanel {
        ui: side.ui
        active: side.open
        width: parent.width
        maxListH: card.height - 2 * side.pad - insights.height - 18 - 30
      }
    }
  }
}
