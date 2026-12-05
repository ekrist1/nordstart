import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "AppSearch.js" as AppSearch
import "AppIcons.js" as AppIcons

// Omarchy 4.0.3+ scopes appLibrary to menu plugins. Keep a local catalog for
// Nordstart's bar-widget entry, while using the host library when available.
// Mirrors Omarchy 4.6's AppLibrary icon index and theme-revision watching so
// newly installed apps and theme-colored icons update live without a restart.
Item {
  id: root
  readonly property string omarchyPath: Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy"
  readonly property string home: Quickshell.env("HOME")
  readonly property string userIconsPath: (Quickshell.env("XDG_DATA_HOME") || home + "/.local/share") + "/icons/"

  property var configuredHides: ({})
  property var desktopHides: ({})
  property var iconIndex: ({})
  property bool iconRescanQueued: false
  property int themeRevision: 0
  property string lastLinksRevision: ""
  property bool iconsRevisionInitialized: false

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

  function parseIconIndex(text) {
    var next = ({})
    var lines = String(text || "").split(/\n/)
    for (var i = 0; i < lines.length; i++) {
      var value = lines[i].trim()
      if (!value) continue
      var slash = value.lastIndexOf("/")
      var file = slash >= 0 ? value.slice(slash + 1) : value
      var dot = file.lastIndexOf(".")
      var name = dot > 0 ? file.slice(0, dot) : file
      if (name.length > 0 && next[name] === undefined) next[name] = value
    }
    return next
  }

  function iconIndexScanCommand() {
    return [
      'dirs=("$HOME/.icons" "${XDG_DATA_HOME:-$HOME/.local/share}/icons");',
      'IFS=":" read -ra xdg_dirs <<< "${XDG_DATA_DIRS:-/usr/local/share:/usr/share}";',
      'for d in "${xdg_dirs[@]}"; do [[ -n $d ]] && dirs+=("$d/icons"); done;',
      '{',
      '  for base in "${dirs[@]}"; do',
      '    [[ -d $base ]] && find "$base" \\( \\( -path "*/apps/*" -o -path "*/devices/*" \\) \\( -name "*.svg" -o -name "*.png" \\) -o \\( -path "*/mimetypes/*" -name "application-x-executable.png" \\) \\) 2>/dev/null;',
      '    echo;',
      '  done;',
      '  find /usr/share/pixmaps -maxdepth 1 \\( -name "*.svg" -o -name "*.png" \\) 2>/dev/null;',
      '} | awk \'',
      '!length { dir++; next }',
      '{',
      '  name = $0; sub(/^.*\\//, "", name); sub(/\\.[^.]+$/, "", name);',
      '  if (!length(name)) next;',
      '  is_png = !/\\.svg$/;',
      '  tier = ($0 ~ /\\/(Adwaita|AdwaitaLegacy|hicolor)\\//) ? 0 : ($0 ~ /\\/HighContrast\\//) ? 2 : 1;',
      '  sz = is_png && match($0, /\\/[0-9]+x[0-9]+[@\\/]/) ? substr($0, RSTART + 1) + 0 : 0;',
      '  if (!(name in best)) {',
      '    order[++count] = name;',
      '    best[name] = $0; best_png[name] = is_png; best_dir[name] = dir; best_tier[name] = tier; best_sz[name] = sz;',
      '  } else if (!is_png) {',
      '    if (best_png[name] || (dir == best_dir[name] && tier < best_tier[name])) { best[name] = $0; best_png[name] = 0; best_dir[name] = dir; best_tier[name] = tier; best_sz[name] = 0 }',
      '  } else if (best_png[name] && (dir < best_dir[name] || (dir == best_dir[name] && (tier < best_tier[name] || (tier == best_tier[name] && sz > best_sz[name]))))) {',
      '    best[name] = $0; best_dir[name] = dir; best_tier[name] = tier; best_sz[name] = sz;',
      '  }',
      '}',
      'END {',
      '  for (i = 1; i <= count; i++) if (!best_png[order[i]]) print best[order[i]];',
      '  for (i = 1; i <= count; i++) if (best_png[order[i]]) print best[order[i]];',
      '}\''
    ].join(" ")
  }

  function refreshIcons() {
    if (!root.enabled) return
    if (iconIndexScan.running) root.iconRescanQueued = true
    else iconIndexScan.running = true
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
    var revision = root.themeRevision
    var value = String(icon || "")
    if (value.indexOf("file://") === 0 || value.indexOf("image://") === 0) return value
    if (value.charAt(0) === "/") return Util.fileUrl(value)
    if (value && root.iconIndex && Object.prototype.hasOwnProperty.call(root.iconIndex, value)) {
      var indexed = root.iconIndex[value]
      if (indexed)
        return Util.fileUrl(indexed) + (indexed.indexOf(root.userIconsPath) === 0 ? "?theme=" + revision : "")
    }
    var resolved = AppIcons.iconSource(value, Quickshell.iconPath, Util.fileUrl)
    if (resolved) return resolved
    var fallback = root.iconIndex && root.iconIndex["application-x-executable"]
    return fallback ? Util.fileUrl(fallback) : ""
  }

  FileView {
    path: root.omarchyPath + "/default/omarchy/launcher.hides"
    watchChanges: true
    printErrors: false
    onLoaded: root.configuredHides = root.hiddenIds(text())
    onFileChanged: reload()
    onLoadFailed: root.configuredHides = ({})
  }

  // Omarchy redraws themed app icons in place on theme switches and updates
  // icons.revision; bumping themeRevision invalidates Qt's cached image URLs.
  FileView {
    path: root.home + "/.local/state/omarchy/current/icons.revision"
    watchChanges: root.enabled
    preload: true
    printErrors: false
    onFileChanged: reload()
    onLoadFailed: root.iconsRevisionInitialized = true
    onLoaded: {
      var parts = String(text() || "").trim().split(/\s+/)
      var linksRev = parts.length >= 2 ? parts[1] : ""
      if (!root.iconsRevisionInitialized) {
        root.iconsRevisionInitialized = true
        root.lastLinksRevision = linksRev
        return
      }
      root.themeRevision++
      if (linksRev === "" || linksRev !== root.lastLinksRevision || Object.keys(root.iconIndex).length === 0) {
        root.lastLinksRevision = linksRev
        root.refreshIcons()
      }
    }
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

  Process {
    id: iconIndexScan
    command: ["bash", "-c", root.iconIndexScanCommand()]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.iconIndex = root.parseIconIndex(text)
    }
    onExited: {
      if (root.iconRescanQueued) {
        root.iconRescanQueued = false
        if (root.enabled) running = true
      }
    }
  }

  Timer {
    id: refreshTimer
    interval: 750
    onTriggered: {
      if (!root.enabled) return
      if (hiddenScan.running) restart()
      else hiddenScan.running = true
      root.refreshIcons()
    }
  }

  Connections {
    target: DesktopEntries.applications
    function onValuesChanged() { if (root.enabled) refreshTimer.restart() }
  }
  onEnabledChanged: if (enabled) refreshTimer.restart()
  Component.onCompleted: {
    if (!enabled) return
    hiddenScan.running = true
    iconIndexScan.running = true
  }
}
