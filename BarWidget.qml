import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "NordstartModel.js" as Model
import "AppIcons.js" as AppIcons

// Workspace pills plus the Nordstart launcher. Nordstart clones the stock
// workspace widget, so the pills replace (rather than duplicate) Omarchy's
// workspace numbers while the grid button preserves the full launcher.
BarWidget {
  id: root
  moduleName: "io.github.ekrist1.nordstart"

  readonly property bool hoverOpen: setting("hoverOpen", true) === true
  readonly property int workspaceCount: Model.clampWorkspaceCount(setting("workspaceCount", 9))
  readonly property string workspaceBarStyle: String(setting("workspaceBarStyle", "Workspace pills"))
  readonly property string workspaceBarVisibility: String(setting("workspaceBarVisibility", "First five and occupied"))
  readonly property string workspaceHoverPreview: String(setting("workspaceHoverPreview", "Window list"))
  readonly property string workspaceIconStyle: String(setting("workspaceIconStyle", "Monochrome"))
  readonly property bool showLauncherButton: setting("showLauncherButton", true) === true
  readonly property var appNames: Model.parseNameMap(setting("appNames", null))
  readonly property var workspaceNames: setting("workspaceNames", "")
  readonly property var hostAppLibrary: bar && bar.shell ? bar.shell.appLibrary : null
  readonly property var appLibrary: hostAppLibrary || localAppLibrary
  readonly property bool pillsVisible: workspaceBarStyle.toLowerCase().indexOf("pill") >= 0
  readonly property bool launcherVisible: showLauncherButton || !pillsVisible
  readonly property bool hyprlandUsesLua: Hyprland.usingLua !== false
  readonly property int focusedWorkspaceId: Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1
  readonly property var monitor: root.barScreen ? Hyprland.monitorFor(root.barScreen) : Hyprland.focusedMonitor
  readonly property string monitorName: root.monitor ? root.monitor.name : ""
  property var monitorBlocks: ({})
  readonly property int activeWorkspaceId: (root.monitor && root.monitor.focused)
    ? root.focusedWorkspaceId
    : (root.monitor && root.monitor.activeWorkspace ? root.monitor.activeWorkspace.id : root.focusedWorkspaceId)
  readonly property int workspaceBlock: {
    var block = root.monitorBlocks[root.monitorName]
    if (block !== undefined) return block
    return root.activeWorkspaceId > 0 ? Model.workspaceBlockOf(root.activeWorkspaceId) : 0
  }
  readonly property var computedWorkspaceIds: {
    var _ = Hyprland.workspaces.values
    var __ = Hyprland.focusedWorkspace
    return Model.workspaceBarIds(root.workspaceCount, Hyprland.workspaces,
                                 root.activeWorkspaceId, root.workspaceBarVisibility,
                                 root.workspaceBlock, root.monitorName)
  }
  // Kept stable across workspace switches when the set of shown IDs has not
  // changed, so the Repeater updates `focused` in place instead of destroying
  // and recreating every pill (and reloading every SVG icon) on each switch.
  property var visibleWorkspaceIds: []

  function syncVisibleWorkspaceIds() {
    var next = root.computedWorkspaceIds
    var prev = root.visibleWorkspaceIds
    if (prev && prev.length === next.length) {
      var same = true
      for (var i = 0; i < next.length; i++) {
        if (prev[i] !== next[i]) { same = false; break }
      }
      if (same) return
    }
    root.visibleWorkspaceIds = next
  }

  onComputedWorkspaceIdsChanged: syncVisibleWorkspaceIds()
  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false
  readonly property bool popoutSwitchClosing: panelLoader.item ? panelLoader.item.popoutSwitchClosing === true : false
  readonly property Item openPanelIndicatorItem: launcherButton
  readonly property real openPanelIndicatorWidth: launcherButton.width
  readonly property real openPanelIndicatorHeight: Math.max(Style.space(10), Math.round(Style.bar.iconSlot * 0.55))

  property int previewWorkspaceId: 0
  property var previewAnchor: null
  // Which pill the pointer is actually on, or 0. The preview must never be
  // closed while this is set -- see the comment on previewCloseTimer.
  property int hoveredWorkspaceId: 0
  property int pendingPreviewWorkspaceId: 0
  property var pendingPreviewAnchor: null

  readonly property var previewWorkspace: Model.workspaceById(Hyprland.workspaces, previewWorkspaceId)
  readonly property var previewWindows: previewWorkspace && previewWorkspace.toplevels
    ? previewWorkspace.toplevels.values : []
  readonly property var previewPrimary: Model.primaryToplevel(previewWorkspace)
  readonly property var previewCaptureSource: previewPrimary && previewPrimary.wayland
    ? previewPrimary.wayland : null
  readonly property bool livePreview: workspaceHoverPreview.toLowerCase().indexOf("live") >= 0
  readonly property bool previewShouldStayOpen: root.hoveredWorkspaceId > 0 || workspacePreview.containsMouse
  // One row unit: a window row plus the gap above it.
  readonly property int previewRowUnit: Style.space(42) + Style.spacing.sm
  // Sizes the popup *window*, which stays frozen while the pointer crosses
  // pills; the card inside it sizes to whichever workspace is hovered. It only
  // moves when a window is actually opened or closed.
  readonly property int previewMaxWindows: {
    var _ = Hyprland.workspaces.values
    var __ = Hyprland.activeToplevel
    var ids = root.visibleWorkspaceIds
    var most = 1
    for (var i = 0; i < ids.length; i++) {
      var ws = Model.workspaceById(Hyprland.workspaces, ids[i])
      var count = ws && ws.toplevels && ws.toplevels.values ? ws.toplevels.values.length : 0
      if (count > most) most = count
    }
    return most
  }
  readonly property bool monochromeWorkspaceIcons: workspaceIconStyle.toLowerCase().indexOf("mono") >= 0
  readonly property bool showSwitchOverlay: setting("workspaceSwitchOverlay", true) === true
  readonly property var barScreen: root.QsWindow.window ? root.QsWindow.window.screen : null
  // Nothing flashes until the shell has settled: Hyprland reports the real
  // focused workspace a beat after start, and that is not a switch.
  property bool switchOverlayArmed: false
  property int lastFocusedWorkspaceId: 0
  // Touchpads scroll in small steps; one workspace per notch's worth.
  property real wheelAccumulated: 0
  // Deferred action queued when the lazy Panel.qml loader is woken on first use.
  property var pendingPanelAction: null

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  LocalAppLibrary {
    id: localAppLibrary
    enabled: !root.hostAppLibrary
  }

  implicitWidth: barLayout.implicitWidth
  implicitHeight: barLayout.implicitHeight

  function workspaceById(id) {
    return Model.workspaceById(Hyprland.workspaces, id)
  }

  function workspaceInfo(id) {
    return Model.workspacePresentation(workspaceById(id), DesktopEntries, root.appNames,
                                       Model.workspaceName(root.workspaceNames, id))
  }

  function workspaceIcon(id) {
    var top = Model.primaryToplevel(workspaceById(id))
    if (!top) return ""
    var cls = Model.toplevelClass(top)
    var entry = Model.lookupEntry(cls, DesktopEntries)
    return entry && entry.icon ? String(entry.icon) : cls
  }

  function windowIcon(top) {
    if (!top) return ""
    var cls = Model.toplevelClass(top)
    var entry = Model.lookupEntry(cls, DesktopEntries)
    return entry && entry.icon ? String(entry.icon) : cls
  }

  function iconSource(icon) {
    return root.appLibrary ? root.appLibrary.iconSource(icon)
      : AppIcons.iconSource(icon, Quickshell.iconPath, Util.fileUrl)
  }

  function focusWorkspace(id) {
    closeWorkspacePreview()
    var request = Model.focusWorkspaceDispatch(id, root.hyprlandUsesLua, root.workspaceBlock, root.monitorName)
    if (!request) return
    Hyprland.dispatch(request)
  }

  function focusWindow(top) {
    closeWorkspacePreview()
    if (!top) return
    if (top.wayland && typeof top.wayland.activate === "function") {
      top.wayland.activate()
      return
    }
    var address = Model.toplevelAddress(top)
    if (!address) return
    Hyprland.dispatch(root.hyprlandUsesLua
      ? ("hl.dsp.focus({ window = \"address:" + address + "\" })")
      : ("focuswindow address:" + address))
  }

  function closeWindow(top) {
    if (!top) return
    if (top.wayland && typeof top.wayland.close === "function") {
      top.wayland.close()
      return
    }
    var request = Model.closeWindowDispatch(Model.toplevelAddress(top), root.hyprlandUsesLua)
    if (request) Hyprland.dispatch(request)
  }

  function scheduleWorkspacePreview(id, anchor) {
    if (workspaceHoverPreview.toLowerCase() === "off") return
    // The launcher panel owns the screen while it is open; a hover preview
    // would take the bar's popout slot from it and close it.
    if (root.opened) return
    previewCloseTimer.stop()
    pendingPreviewWorkspaceId = id
    pendingPreviewAnchor = anchor
    previewOpenTimer.restart()
  }

  function showWorkspacePreview(id, anchor) {
    previewOpenTimer.stop()
    previewCloseTimer.stop()
    // Re-anchoring repositions and resizes a live window, which is visible as
    // a flicker. Nothing to do when the pointer is back on the pill already
    // being shown.
    if (workspacePreview.open && previewWorkspaceId === id && previewAnchor === anchor) return
    previewWorkspaceId = id
    previewAnchor = anchor
    workspacePreview.open = true
  }

  function schedulePreviewClose() {
    // Deliberately does NOT stop previewOpenTimer. Qt does not guarantee that
    // pill A's exit is delivered before pill B's enter, so cancelling the
    // pending open here would sometimes throw away the open that B just
    // scheduled and close the preview while the pointer sits on B. The open
    // timer re-checks that its pill is still hovered, so leaving a stale
    // pending open armed is harmless.
    previewCloseTimer.restart()
  }

  function closeWorkspacePreview() {
    previewOpenTimer.stop()
    previewCloseTimer.stop()
    root.hoveredWorkspaceId = 0
    workspacePreview.open = false
  }

  function ensurePanel(action) {
    if (panelLoader.item) return true
    root.pendingPanelAction = action
    panelLoader.active = true
    return false
  }

  function open() {
    closeWorkspacePreview()
    if (!ensurePanel({ kind: "open" })) return
    panelLoader.item.open()
  }

  function close() {
    root.pendingPanelAction = null
    if (panelLoader.item) panelLoader.item.close()
  }

  function togglePanel() {
    closeWorkspacePreview()
    if (!ensurePanel({ kind: "open" })) return
    panelLoader.item.toggle()
  }

  // IPC entry points into a specific view. Asking for the view that is
  // already showing closes it, so one Hyprland binding toggles, the way
  // Mission Control and Task View do.
  function openView(view, query) {
    closeWorkspacePreview()
    if (!ensurePanel({ kind: "view", view: view, query: query || "" })) return
    var panel = panelLoader.item
    if (!query && panel.opened && panel.view === view) {
      panel.close()
      return
    }
    panel.showView(view, query || "")
  }

  // For Ctrl/Super+arrow bindings: left/right walk 1..9 in a line, up/down
  // jump a row of the 3x3 grid, next/prev wrap within the active monitor's block.
  function stepWorkspace(direction) {
    var block = Model.workspaceBlockOf(root.focusedWorkspaceId)
    var slot = Model.workspaceSlotOf(root.focusedWorkspaceId)
    var targetSlot = Model.gridNeighbor(slot, direction, root.workspaceCount, 3)
    var target = Model.workspaceIdForSlot(targetSlot, block)
    if (target > 0 && target !== root.focusedWorkspaceId) root.focusWorkspace(target)
  }

  onFocusedWorkspaceIdChanged: {
    var previous = root.lastFocusedWorkspaceId
    root.lastFocusedWorkspaceId = root.focusedWorkspaceId
    if (!root.switchOverlayArmed || !root.showSwitchOverlay || previous === root.focusedWorkspaceId) return
    // The launcher already shows the grid; the overlay would sit on top of it.
    if (root.opened) return
    var id = root.focusedWorkspaceId
    var slot = Model.workspaceSlotOf(id)
    if (!(slot >= 1 && slot <= root.workspaceCount)) return
    // One bar per monitor, one overlay each: only the monitor that switched.
    var monitor = Hyprland.focusedMonitor
    if (monitor && root.barScreen && monitor.name !== root.barScreen.name) return
    switchOverlay.flash(id)
  }

  Component.onCompleted: {
    root.lastFocusedWorkspaceId = root.focusedWorkspaceId
    root.syncVisibleWorkspaceIds()
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = event ? String(event.name) : ""
      var multiMonitor = Hyprland.monitors && Hyprland.monitors.values && Hyprland.monitors.values.length > 1
      var switched = multiMonitor && name === "workspacev2" && root.monitor !== null && root.monitor.focused
      if (switched || name === "moveworkspacev2" || name === "changeworkspaceid") {
        Hyprland.refreshMonitors()
        Hyprland.refreshWorkspaces()
      }
    }
  }

  FileView {
    path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy/monitors/workspaces"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.monitorBlocks = Model.parseMonitorBlocks(text())
    onLoadFailed: root.monitorBlocks = ({})
  }

  Timer {
    interval: 1500
    running: true
    onTriggered: root.switchOverlayArmed = true
  }

  SwitchOverlay {
    id: switchOverlay
    host: root
    screen: root.barScreen
  }

  // Scroll over the pills to walk them, like the Windows/GNOME taskbar. Down
  // is forward, matching Omarchy's Super+scroll.
  WheelHandler {
    target: null
    enabled: root.pillsVisible
    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
    onWheel: function(event) {
      var delta = event.angleDelta.y !== 0 ? event.angleDelta.y : event.angleDelta.x
      var wheel = Util.wheelSteps(root.wheelAccumulated, delta)
      root.wheelAccumulated = wheel.remainder
      if (wheel.steps === 0) return
      var step = wheel.steps < 0 ? 1 : -1
      var target = Model.adjacentBarWorkspace(root.visibleWorkspaceIds, root.activeWorkspaceId, step)
      if (target > 0) root.focusWorkspace(target)
    }
  }

  function closeForPopoutSwitch() {
    root.pendingPanelAction = null
    closeWorkspacePreview()
    if (panelLoader.item) panelLoader.item.closeForPopoutSwitch()
  }

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = launcherButton
    if ("hostWidget" in target) target.hostWidget = root
  }

  onBarChanged: injectPanel()
  onSettingsChanged: injectPanel()
  onPillsVisibleChanged: if (!pillsVisible) closeWorkspacePreview()
  onWorkspaceHoverPreviewChanged: if (workspaceHoverPreview.toLowerCase() === "off") closeWorkspacePreview()

  Loader {
    id: panelLoader
    active: false
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      var pending = root.pendingPanelAction
      root.pendingPanelAction = null
      Qt.callLater(function() {
        root.injectPanel()
        if (!pending || !panelLoader.item) return
        if (pending.kind === "view") panelLoader.item.showView(pending.view, pending.query)
        else panelLoader.item.open()
      })
    }
  }

  ShellIpc {
    target: "io.github.ekrist1.nordstart"

    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.togglePanel() }
    function apps(): void { root.openView("apps", "") }
    function search(query: string): void { root.openView("apps", query) }
    function windows(): void { root.openView("windows", "") }
    function overview(): void { root.openView("overview", "") }
    function store(): void { root.openView("store", "") }
    function help(): void { root.openView("help", "") }
    function workspace(direction: string): void { root.stepWorkspace(direction) }
  }

  component PillIcon: Item {
    required property string icon
    required property color tint

    Image {
      id: pillIconImage
      anchors.fill: parent
      fillMode: Image.PreserveAspectFit
      sourceSize.width: Math.round(Math.min(width, height) * Screen.devicePixelRatio)
      sourceSize.height: Math.round(Math.min(width, height) * Screen.devicePixelRatio)
      source: root.iconSource(icon)
      asynchronous: true
      visible: !root.monochromeWorkspaceIcons
      layer.enabled: root.monochromeWorkspaceIcons
    }

    MultiEffect {
      anchors.fill: pillIconImage
      source: pillIconImage
      visible: root.monochromeWorkspaceIcons
      colorization: 1.0
      colorizationColor: tint
    }
  }

  GridLayout {
    id: barLayout
    anchors.fill: parent
    columns: root.vertical ? 1 : Math.max(1, root.visibleWorkspaceIds.length + (root.launcherVisible ? 1 : 0))
    columnSpacing: Style.space(2)
    rowSpacing: Style.space(2)

    Repeater {
      model: root.pillsVisible ? root.visibleWorkspaceIds : []

      Item {
        id: workspacePill
        required property int modelData
        required property int index
        readonly property int workspaceId: modelData
        readonly property int workspaceSlot: Model.workspaceSlotOf(workspaceId)
        readonly property bool firstGuest: Model.workspaceBlockOf(workspaceId) !== root.workspaceBlock
          && index > 0
          && Model.workspaceBlockOf(root.visibleWorkspaceIds[index - 1]) === root.workspaceBlock
        readonly property var workspace: {
          var _ = Hyprland.workspaces.values
          return root.workspaceById(workspaceId)
        }
        readonly property var info: {
          var _ = workspace && workspace.toplevels ? workspace.toplevels.values : null
          var __ = Hyprland.activeToplevel
          return root.workspaceInfo(workspaceId)
        }
        readonly property bool focused: root.activeWorkspaceId === workspaceId
        readonly property string appIcon: {
          var _ = workspace && workspace.toplevels ? workspace.toplevels.values : null
          var __ = Hyprland.activeToplevel
          return root.workspaceIcon(workspaceId)
        }
        readonly property bool hovered: pillMouse.containsMouse
        readonly property color ink: root.bar ? root.bar.barForeground : Color.foreground
        // On a filled tile the label has to invert; an empty workspace fades
        // instead of relying on a border to say it is empty.
        readonly property color label: workspacePill.focused
          ? (root.bar && root.bar.themeContrastForeground !== undefined
              ? root.bar.themeContrastForeground : Color.background)
          : Qt.rgba(ink.r, ink.g, ink.b, workspacePill.occupied ? 1.0 : 0.45)

        readonly property bool occupied: info.occupied
        // A gap sets visiting workspaces (from an unplugged monitor) apart.
        Layout.leftMargin: firstGuest && !root.vertical ? Style.space(6) : 0
        Layout.topMargin: firstGuest && root.vertical ? Style.space(6) : 0
        // Uniform tiles: every workspace takes the same slot whether or not it
        // has an app icon, so the bar keeps its rhythm and never reflows as
        // windows open and close.
        Layout.preferredWidth: root.vertical ? root.barSize : Style.space(38)
        Layout.preferredHeight: root.vertical ? Style.space(38) : root.barSize

        Rectangle {
          id: tile
          anchors.centerIn: parent
          width: parent.width - Style.space(2)
          height: root.vertical
            ? parent.height - Style.space(2)
            : Math.min(parent.height - Style.space(8), Style.space(30))
          // A squircle, not a lozenge: Style.cornerRadius tracks Hyprland's
          // decoration:rounding, so the tiles echo the window corners. Clamped
          // so a theme with no rounding still reads as a tile, and a very
          // round one never collapses back into a pill.
          radius: Math.max(Style.space(5), Math.min(Style.cornerRadius, height / 2 - Style.space(2)))

          // State is carried by fill alone -- no borders. The focused tile
          // takes the theme accent at full strength (the same colour the bar
          // uses for its own open-panel mark); the rest are washes of the bar
          // foreground, so occupied and empty differ only in weight.
          color: workspacePill.focused
            ? Color.accent
            : Qt.rgba(workspacePill.ink.r, workspacePill.ink.g, workspacePill.ink.b,
                      workspacePill.hovered ? 0.20 : (workspacePill.occupied ? 0.11 : 0.05))

          Behavior on color {
            ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
          }

          RowLayout {
            visible: !root.vertical
            anchors.centerIn: parent
            spacing: Style.space(3)

            Text {
              textFormat: Text.PlainText
              text: String(workspacePill.workspaceSlot)
              color: workspacePill.label
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              horizontalAlignment: Text.AlignHCenter

              Behavior on color {
                ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
              }
            }

            PillIcon {
              visible: workspacePill.appIcon.length > 0
              Layout.preferredWidth: Style.space(15)
              Layout.preferredHeight: Style.space(15)
              icon: workspacePill.appIcon
              tint: workspacePill.label
            }
          }

          ColumnLayout {
            visible: root.vertical
            anchors.centerIn: parent
            spacing: 0

            Text {
              textFormat: Text.PlainText
              Layout.alignment: Qt.AlignHCenter
              text: String(workspacePill.workspaceSlot)
              color: workspacePill.label
              font.family: Style.font.family
              font.pixelSize: Style.font.caption

              Behavior on color {
                ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
              }
            }

            PillIcon {
              visible: workspacePill.appIcon.length > 0
              Layout.alignment: Qt.AlignHCenter
              Layout.preferredWidth: Style.space(14)
              Layout.preferredHeight: Style.space(14)
              icon: workspacePill.appIcon
              tint: workspacePill.label
            }
          }
        }

        MouseArea {
          id: pillMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onEntered: {
            root.hoveredWorkspaceId = workspacePill.workspaceId
            root.scheduleWorkspacePreview(workspacePill.workspaceId, workspacePill)
          }
          onExited: {
            // Only give up the shared slot if it is still ours: a spurious
            // enter on another pill may already have claimed it.
            if (root.hoveredWorkspaceId === workspacePill.workspaceId) root.hoveredWorkspaceId = 0
            root.schedulePreviewClose()
          }
          onClicked: root.focusWorkspace(workspacePill.workspaceId)
        }
      }
    }

    Item {
      id: launcherButton
      visible: root.launcherVisible
      Layout.preferredWidth: visible ? Style.bar.iconSlot : 0
      Layout.preferredHeight: visible ? root.barSize : 0

      property var registeredBar: null
      readonly property bool hovered: launcherMouse.containsMouse
      readonly property color foreground: root.bar ? root.bar.barForeground : Color.foreground

      // Required by the bar: moduleTargetClickable() rejects any registered
      // click target without a triggerPress function, so leaving this out
      // makes registerClickTarget below a no-op and the bar can never route a
      // click here (Bar.qml moduleClickTargetAt).
      function triggerPress(mouseButton) {
        if (root.bar) root.bar.hideTooltip(launcherButton)
        if (mouseButton === Qt.RightButton || mouseButton === Qt.MiddleButton) return
        root.togglePanel()
      }

      function syncClickRegistration() {
        if (registeredBar && registeredBar.unregisterClickTarget)
          registeredBar.unregisterClickTarget(launcherButton)
        registeredBar = root.bar
        if (registeredBar && registeredBar.registerClickTarget)
          registeredBar.registerClickTarget(launcherButton)
      }

      onVisibleChanged: if (!visible && root.bar) root.bar.hideTooltip(launcherButton)
      Component.onCompleted: syncClickRegistration()
      Component.onDestruction: {
        if (registeredBar && registeredBar.unregisterClickTarget)
          registeredBar.unregisterClickTarget(launcherButton)
      }

      Connections {
        target: root
        function onBarChanged() { launcherButton.syncClickRegistration() }
      }

      Rectangle {
        anchors.fill: parent
        radius: Style.cornerRadius
        color: launcherButton.hovered || root.opened
          ? Style.hoverFillFor(launcherButton.foreground, Color.accent)
          : "transparent"
      }

      Grid {
        id: launcherGlyph
        anchors.centerIn: parent
        columns: 3
        // Derived from the icon canvas, never from the Grid's own width: the
        // width depends on the spacing, so binding spacing to width is a
        // polish() loop that keeps the bar from settling its layout.
        rowSpacing: Math.max(1, Math.round(Style.bar.iconCanvas * 0.14))
        columnSpacing: rowSpacing
        readonly property int cell: Math.max(2, Math.floor((Style.bar.iconCanvas - rowSpacing * 2) / 3))

        Repeater {
          model: 9
          Rectangle {
            width: launcherGlyph.cell
            height: launcherGlyph.cell
            radius: Math.max(1, Math.round(launcherGlyph.cell * 0.25))
            color: launcherButton.hovered || root.opened
              ? Style.hoverStateColor(launcherButton.foreground, Color.accent)
              : launcherButton.foreground
          }
        }
      }

      MouseArea {
        id: launcherMouse
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: {
          root.closeWorkspacePreview()
          if (root.bar) root.bar.showTooltip(launcherButton, strings.t("launcher.tooltip"))
          if (root.hoverOpen) launcherOpenTimer.restart()
        }
        onExited: {
          if (root.bar) root.bar.hideTooltip(launcherButton)
          launcherOpenTimer.stop()
        }
        onClicked: function(mouse) {
          launcherOpenTimer.stop()
          launcherButton.triggerPress(mouse.button)
        }
      }
    }
  }

  Timer {
    id: launcherOpenTimer
    interval: 160
    onTriggered: if (root.hoverOpen && launcherMouse.containsMouse && !root.opened) root.open()
  }

  Timer {
    id: previewOpenTimer
    interval: 160
    // Re-check that the pointer is still on the pill that asked. A pending
    // open can outlive the hover that scheduled it -- the pointer moves on, or
    // the popup (a separate window, stacked over the bar) takes the pointer
    // for a frame -- and without this the preview switches to a workspace the
    // pointer has already left.
    onTriggered: {
      var anchor = root.pendingPreviewAnchor
      if (!anchor || anchor.hovered !== true) return
      root.showWorkspacePreview(root.pendingPreviewWorkspaceId, anchor)
    }
  }

  Timer {
    id: previewCloseTimer
    interval: 180
    // Decide from live hover state, not from the exit that armed the timer:
    // by the time this fires the pointer may be on another pill, or back on
    // the same one. Trusting the stale event is what closed the preview while
    // the pointer was still on a pill.
    onTriggered: if (!root.previewShouldStayOpen) workspacePreview.open = false
  }

  // Built on PopupWindow rather than PopupCard because the window must keep a
  // constant size. Resizing a mapped popup is what tore: the surface size and
  // the popup position are separate commits, so one frame shows them
  // disagreeing -- the card landing over the pills, or a gap below it.
  //
  // So the *window* is frozen (sized for the busiest workspace on the bar, and
  // fully transparent) while the *card* inside it resizes freely to whichever
  // workspace is hovered. Repainting a smaller card inside an unchanged window
  // happens within one frame, so growing and shrinking are both clean. Input
  // is masked to the card so the oversized transparent window does not swallow
  // clicks meant for what is behind it.
  PopupWindow {
    id: workspacePreview

    property bool open: false
    readonly property bool containsMouse: cardHover.hovered
    readonly property var anchorWindow: root.QsWindow.window
    readonly property var popupScreen: anchorWindow ? anchorWindow.screen : null
    readonly property int margin: Style.gapsOut
    readonly property int padding: Style.spacing.popupPadding
    readonly property var borderSpec: Border.localOrSurfaceSpec("popups", "border",
                                                                Color.popups.border, Color.popups.border,
                                                                Math.max(1, Style.space(2)))
    readonly property bool barAtBottom: !!(root.bar && root.bar.position === "bottom")
    // How far the window had to be pushed back on screen to stay visible. The
    // card slides the opposite way inside the (larger) window to stay level
    // with its pill.
    property real verticalOverflow: 0
    readonly property int verticalInset: padding * 2 + Border.top(borderSpec) + Border.bottom(borderSpec)

    readonly property int cardWidth: {
      var screenW = popupScreen ? popupScreen.width : 0
      // A vertical bar sits beside the card, so it eats into the width.
      var barW = root.vertical && anchorWindow ? anchorWindow.width : 0
      var avail = screenW > 0 ? screenW - barW - margin * 2 : Style.space(300)
      return Math.round(Math.min(Style.space(300), Math.min(avail, Style.space(420))))
    }
    readonly property int windowHeight: {
      var screenH = popupScreen ? popupScreen.height : 0
      var avail = screenH > 0 ? screenH - margin * 2 : Style.space(440)
      var wanted = root.previewRowUnit * root.previewMaxWindows
        + previewHeader.implicitHeight + previewContent.spacing
        + (root.livePreview ? Style.space(150) + previewContent.spacing : 0)
        + verticalInset
      return Math.round(Math.min(wanted, Math.min(avail, Style.space(440))))
    }

    visible: open || card.opacity > 0
    color: "transparent"
    implicitWidth: cardWidth
    implicitHeight: windowHeight
    mask: Region { item: card }

    anchor {
      id: previewAnchorSpec
      window: workspacePreview.anchorWindow
      adjustment: PopupAdjustment.Slide
      edges: Edges.Top | Edges.Left
      gravity: Edges.Bottom | Edges.Right
      rect.width: 1
      rect.height: 1

      // The same placement PopupCard performs, but computed from the frozen
      // window height, so the rect stays put for the whole hover session.
      onAnchoring: {
        var win = workspacePreview.anchorWindow
        if (!win || !root.bar) return
        var w = workspacePreview.implicitWidth
        var h = workspacePreview.implicitHeight
        var m = workspacePreview.margin
        var localX
        var localY

        if (root.vertical) {
          // On a vertical bar the pills are stacked, so the card has to sit
          // beside the one being hovered -- centring on the whole strip would
          // park it next to an unrelated workspace, or below the strip
          // entirely. Horizontal bars stay centred on the widget: the card is
          // about as wide as the strip there, so tracking each pill would
          // reposition the window on every crossing for no visible gain.
          var pill = root.previewAnchor
          var pillY = 0
          var pillH = root.height
          if (pill && pill !== root) {
            pillY = pill.mapToItem(root, 0, 0).y
            pillH = pill.height
          }
          localX = root.bar.position === "right" ? (-w - m) : (root.width + m)
          localY = pillY + pillH / 2 - h / 2
        } else {
          localX = root.width / 2 - w / 2
          localY = workspacePreview.barAtBottom ? (-h - m) : (root.height + m)
        }

        var point = win.contentItem.mapFromItem(root, localX, localY)
        if (root.vertical) {
          var wanted = point.y
          point.y = Math.max(m, Math.min(point.y, win.height - h - m))
          workspacePreview.verticalOverflow = wanted - point.y
        } else {
          point.x = Math.max(m, Math.min(point.x, win.width - w - m))
        }
        previewAnchorSpec.rect.x = Math.round(point.x)
        previewAnchorSpec.rect.y = Math.round(point.y)
      }
    }

    onContainsMouseChanged: {
      if (containsMouse) previewCloseTimer.stop()
      else root.schedulePreviewClose()
    }

    // anchorItem is the widget, not the pill, so nothing tells Quickshell to
    // re-place the window when the pointer moves to another pill. Only needed
    // on a vertical bar, where the placement depends on which pill it is.
    Connections {
      target: root
      enabled: root.vertical
      function onPreviewAnchorChanged() {
        if (workspacePreview.open) workspacePreview.anchor.updateAnchor()
      }
    }

    BorderSurface {
      id: card
      width: workspacePreview.cardWidth
      // Sized to the hovered workspace, free to grow and shrink. Expressed
      // against the window's own frozen height rather than `parent`, and
      // positioned with y rather than anchors: mixing an explicit height with
      // anchors here left the height binding frozen at its first value.
      height: Math.min(workspacePreview.windowHeight,
                       Math.round(previewContent.implicitHeight) + workspacePreview.verticalInset)
      // Pinned to the edge nearest the bar, so it grows away from the pointer.
      y: root.vertical
        ? Math.round(Math.max(0, Math.min(workspacePreview.windowHeight - height,
            (workspacePreview.windowHeight - height) / 2 + workspacePreview.verticalOverflow)))
        : (workspacePreview.barAtBottom ? (workspacePreview.windowHeight - height) : 0)
      color: Color.popups.background
      borderSpec: workspacePreview.borderSpec
      padding: workspacePreview.padding
      radius: Style.cornerRadius
      opacity: workspacePreview.open ? 1.0 : 0

      Behavior on opacity {
        NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
      }

      HoverHandler { id: cardHover }

      Item {
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset

        ColumnLayout {
          id: previewContent
          // Width only, never anchors.fill: the card's height is derived from
          // this layout's implicitHeight, so filling the card would make the
          // two define each other and QML would freeze the height.
          width: parent.width
          spacing: Style.spacing.sm

      RowLayout {
        id: previewHeader
        Layout.fillWidth: true

        Text {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          text: {
            var slot = Commons.I18n.formatNumber(Model.workspaceSlotOf(root.previewWorkspaceId))
            var name = Model.workspaceName(root.workspaceNames, root.previewWorkspaceId)
            return name
              ? strings.t("preview.workspaceNamed").arg(slot).arg(name)
              : strings.t("preview.workspace").arg(slot)
          }
          color: Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.heading
          font.weight: Font.DemiBold
        }

        Text {
          textFormat: Text.PlainText
          text: strings.tn("preview.windows", root.previewWindows.length).arg(Commons.I18n.formatNumber(root.previewWindows.length))
          color: Color.foreground
          opacity: 0.55
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
      }

      Item {
        // Reserved for the whole of live mode, not just when a capture exists:
        // collapsing it on an empty workspace would resize the card.
        visible: root.livePreview
        Layout.fillWidth: true
        Layout.preferredHeight: visible ? Style.space(150) : 0
        clip: true

        Rectangle {
          anchors.fill: parent
          radius: Style.cornerRadius
          color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.06)
        }

        ScreencopyView {
          anchors.centerIn: parent
          captureSource: root.previewCaptureSource
          live: workspacePreview.open && root.livePreview
          paintCursor: false
          constraintSize.width: parent.width - Style.space(6)
          constraintSize.height: parent.height - Style.space(6)
        }
      }

      Text {
        textFormat: Text.PlainText
        Layout.fillWidth: true
        // Sized as one window row so the padding below can treat the empty
        // state as a single row and keep the card height constant.
        Layout.preferredHeight: Style.space(42)
        verticalAlignment: Text.AlignVCenter
        visible: root.previewWindows.length === 0
        text: strings.t("preview.empty")
        color: Color.foreground
        opacity: 0.6
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Repeater {
        model: root.previewWindows

        Rectangle {
          id: windowRow
          required property var modelData
          Layout.fillWidth: true
          Layout.preferredHeight: Style.space(42)
          radius: Style.cornerRadius
          color: windowHover.containsMouse ? Style.hoverFill : "transparent"

          RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Style.spacing.sm
            anchors.rightMargin: Style.spacing.sm
            spacing: Style.spacing.sm

            Image {
              Layout.preferredWidth: Style.space(22)
              Layout.preferredHeight: Style.space(22)
              fillMode: Image.PreserveAspectFit
              source: root.iconSource(root.windowIcon(windowRow.modelData))
              asynchronous: true
            }

            ColumnLayout {
              Layout.fillWidth: true
              spacing: 0

              Text {
                textFormat: Text.PlainText
                Layout.fillWidth: true
                text: Model.toplevelTitle(windowRow.modelData) || strings.t("preview.untitledWindow")
                color: Color.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                elide: Text.ElideRight
                maximumLineCount: 1
              }

              Text {
                textFormat: Text.PlainText
                Layout.fillWidth: true
                text: Model.prettyClass(Model.toplevelClass(windowRow.modelData), root.appNames)
                color: Color.foreground
                opacity: 0.55
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
              }
            }

            Text {
              text: windowRow.modelData.activated ? "●" : ""
              color: Color.accent
              font.pixelSize: Style.font.body
            }
          }

          MouseArea {
            id: windowHover
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: function(mouse) {
              if (mouse.button === Qt.MiddleButton) root.closeWindow(windowRow.modelData)
              else root.focusWindow(windowRow.modelData)
            }
          }
        }
      }
        }
      }
    }
  }
}
