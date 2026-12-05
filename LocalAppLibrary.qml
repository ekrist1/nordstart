import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "AppSearch.js" as AppSearch
import "AppIcons.js" as AppIcons

// Omarchy 4.0.3 scopes appLibrary to menu plugins. Keep a local catalog for
// Nordstart's bar-widget entry, while using the host library when available.
Item {
  id: root
  readonly property string omarchyPath: Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy"
  property var configuredHides: ({})
  property var desktopHides: ({})

  function hiddenIds(text) {
    var ids = ({})
    String(text || "").split(/\n/).forEach(function(line) {
      var id = line.trim().replace(/\.desktop$/, "")
      if (id) ids[id] = true
    })
    return ids
  }

  // Omarchy 4.6's desktop-entries.sh emits tab-separated records:
  //   hidden<TAB><id>
  //   dock-click<TAB><mode><TAB><id>
  // Fall back to plain <id> lines if an older script output is ever parsed.
  function desktopHiddenIds(text) {
    var ids = ({})
    String(text || "").split(/\n/).forEach(function(line) {
      if (!line) return
      var fields = line.split("\t")
      if (fields.length >= 2) {
        if (fields[0] !== "hidden") return
        var id = fields[fields.length - 1].trim().replace(/\.desktop$/, "")
        if (id) ids[id] = true
        return
      }
      var plain = line.trim().replace(/\.desktop$/, "")
      if (plain) ids[plain] = true
    })
    return ids
  }

  function terminalCommand(entry) {
    if (!entry || !entry.runInTerminal) return []
    return (entry.command || []).filter(function(word) { return !/^%[a-zA-Z]$/.test(String(word)) })
  }

  function launch(desktopId, name) {
    var id = String(desktopId || "").replace(/\.desktop$/, "")
    if (!id) return
    var command = root.terminalCommand(DesktopEntries.byId(id))
    if (command.length > 0) {
      Util.execArgv(["omarchy-launch-tui"].concat(command))
      return
    }
    Util.execArgv(["uwsm-app", "--", "gtk-launch", "--", id + ".desktop"])
  }

  function sortedEntries(query) {
    return AppSearch.sortedEntries(DesktopEntries.applications.values || [], query, function(entry) {
      var id = String(entry.id || "").replace(/\.desktop$/, "")
      return root.configuredHides[id] === true || root.desktopHides[id] === true
    })
  }

  function iconSource(icon) {
    return AppIcons.iconSource(icon, Quickshell.iconPath, Util.fileUrl)
  }

  FileView {
    path: root.omarchyPath + "/default/omarchy/launcher.hides"
    watchChanges: true
    printErrors: false
    onLoaded: root.configuredHides = root.hiddenIds(text())
    onFileChanged: reload()
    onLoadFailed: root.configuredHides = ({})
  }

  // Retain Omarchy's desktop visibility filtering (OnlyShowIn/NotShowIn and
  // user overrides). A non-login process avoids profile-triggered scan loops.
  Process {
    id: hiddenScan
    command: [root.omarchyPath + "/shell/services/desktop-entries.sh",
      [Quickshell.env("XDG_CURRENT_DESKTOP"), Quickshell.env("XDG_SESSION_DESKTOP"),
       Quickshell.env("DESKTOP_SESSION")].filter(function(v) { return String(v || "").length > 0 }).join(":")]
    stdout: StdioCollector { id: hiddenOutput }
    onExited: function(code) {
      if (code === 0) root.desktopHides = root.desktopHiddenIds(hiddenOutput.text)
    }
  }

  Timer {
    id: refreshTimer
    interval: 750
    onTriggered: {
      if (!root.enabled) return
      if (hiddenScan.running) restart()
      else hiddenScan.running = true
    }
  }

  Connections {
    target: DesktopEntries.applications
    function onValuesChanged() { if (root.enabled) refreshTimer.restart() }
  }
  onEnabledChanged: if (enabled) refreshTimer.restart()
  Component.onCompleted: if (enabled) hiddenScan.running = true
}
