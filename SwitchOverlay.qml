import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Ui
import "NordstartModel.js" as Model

// A brief map of the workspace grid, flashed whenever the focused workspace
// changes -- however it changed: Super+digit, Super+Tab, a swipe, the bar.
// macOS and Windows make a switch legible with a slide animation; Hyprland
// has no such cue, so this shows where you landed relative to the rest.
//
// A layer-shell overlay with an empty input mask and no keyboard focus, so
// it can never take a click or a key from the window underneath.
PanelWindow {
  id: overlay

  // The BarWidget: workspace count, icon lookup, icon style.
  required property var host
  property int workspaceId: 0
  property bool shown: false

  readonly property int columns: 3
  readonly property int tileWidth: Style.space(52)
  readonly property int tileHeight: Style.space(40)
  readonly property int gap: Style.space(6)
  readonly property int workspaceBlock: overlay.host && overlay.host.workspaceBlock !== undefined
    ? overlay.host.workspaceBlock : 0

  visible: shown || card.opacity > 0
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  // Reuse omarchy-osd so Hyprland's no_anim layer rule applies and doesn't
  // stack a 320ms compositor fade on top of our own opacity/scale animation.
  WlrLayershell.namespace: "omarchy-osd"
  implicitWidth: card.width
  implicitHeight: card.height
  mask: Region {}

  function flash(id) {
    overlay.workspaceId = id
    overlay.shown = true
    hideTimer.restart()
  }

  // Long enough to press Super+Tab again at a relaxed pace before the map
  // goes; each switch restarts it, so stepping through several keeps it up.
  Timer {
    id: hideTimer
    interval: 1200
    onTriggered: overlay.shown = false
  }

  Rectangle {
    id: card
    readonly property int rows: Math.ceil(overlay.host.workspaceCount / overlay.columns)
    width: grid.width + Style.space(24)
    height: grid.height + Style.space(24)
    radius: Style.cornerRadius
    color: Color.popups.background
    border.width: Math.max(1, Style.space(1))
    border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.12)
    opacity: overlay.shown ? 1 : 0
    scale: overlay.shown ? 1 : 0.96

    Behavior on opacity {
      NumberAnimation { duration: Style.duration(overlay.shown ? 90 : 200); easing.type: Easing.OutCubic }
    }
    Behavior on scale {
      NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
    }

    Grid {
      id: grid
      anchors.centerIn: parent
      columns: overlay.columns
      spacing: overlay.gap

      Repeater {
        model: Model.workspaceIds(overlay.host.workspaceCount)

        Rectangle {
          id: tile
          required property int modelData
          readonly property int actualId: Model.workspaceIdForSlot(modelData, overlay.workspaceBlock)
          readonly property bool current: overlay.workspaceId === actualId
          readonly property bool occupied: {
            var _ = Hyprland.workspaces.values
            return Model.workspaceOccupied(Model.workspaceById(Hyprland.workspaces, actualId))
          }
          readonly property string icon: overlay.shown ? overlay.host.workspaceIcon(actualId) : ""
          readonly property color ink: tile.current
            ? (overlay.host.bar && overlay.host.bar.themeContrastForeground !== undefined
                ? overlay.host.bar.themeContrastForeground : Color.background)
            : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, tile.occupied ? 0.9 : 0.4)

          width: overlay.tileWidth
          height: overlay.tileHeight
          radius: Math.max(Style.space(5), Math.min(Style.cornerRadius, height / 2 - Style.space(2)))
          color: tile.current
            ? Color.accent
            : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, tile.occupied ? 0.11 : 0.04)

          Behavior on color {
            ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
          }

          Row {
            anchors.centerIn: parent
            spacing: Style.space(4)

            Text {
              textFormat: Text.PlainText
              anchors.verticalCenter: parent.verticalCenter
              text: String(tile.modelData)
              color: tile.ink
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              font.bold: tile.current
            }

            Item {
              visible: tile.icon.length > 0
              anchors.verticalCenter: parent.verticalCenter
              width: Style.space(16)
              height: Style.space(16)

              Image {
                id: tileImage
                anchors.fill: parent
                fillMode: Image.PreserveAspectFit
                sourceSize.width: Math.round(width * Screen.devicePixelRatio)
                sourceSize.height: Math.round(height * Screen.devicePixelRatio)
                source: tile.icon ? overlay.host.iconSource(tile.icon) : ""
                asynchronous: true
                visible: !overlay.host.monochromeWorkspaceIcons
                layer.enabled: overlay.host.monochromeWorkspaceIcons
              }

              MultiEffect {
                anchors.fill: tileImage
                source: tileImage
                visible: overlay.host.monochromeWorkspaceIcons
                colorization: 1.0
                colorizationColor: tile.ink
              }
            }
          }
        }
      }
    }
  }
}
