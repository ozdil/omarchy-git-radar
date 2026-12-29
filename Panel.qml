import QtQuick
import QtQuick.Controls as QQC
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Panel {
  id: root
  moduleName: "ozdil.git-radar"
  ipcTarget: "ozdil.git-radar"
  manageIpc: false

  readonly property bool vertical: bar ? bar.vertical === true : false
  readonly property real barSize: bar ? (Number(bar.barSize) || 0) : 0

  implicitWidth: root.vertical && root.barSize > 0 ? root.barSize : button.implicitWidth
  implicitHeight: root.vertical && root.barSize > 0 ? root.barSize : button.implicitHeight

  // ---- Theme tokens (never hardcode surface/text hex values)
  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color accent: Commons.Color.accent
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color warning: (Commons.Color && Commons.Color["warning"])
    ? Commons.Color["warning"]
    : ((Commons.Color && Commons.Color["yellow"])
      ? Commons.Color["yellow"]
      : ((Commons.Color && Commons.Color["color3"]) ? Commons.Color["color3"] : root.urgent))
  readonly property color successColor: (Commons.Color && Commons.Color["green"])
    ? Commons.Color["green"]
    : ((Commons.Color && Commons.Color["color2"]) ? Commons.Color["color2"] : root.accent)
  readonly property color textSecondary: Util.alpha(foreground, 0.85)
  readonly property color textTertiary: Util.alpha(foreground, 0.65)
  readonly property color subtleFill: Util.alpha(foreground, 0.06)
  readonly property color hoverFill: bar ? Style.hoverFillFor(bar.foreground, Commons.Color.accent) : Util.alpha(foreground, 0.08)
  readonly property color selectedFill: bar ? Style.selectedFillFor(bar.foreground, Commons.Color.accent) : Util.alpha(accent, 0.16)
  readonly property string fontFamily: (bar && bar.fontFamily) || Style.font.family

  readonly property color barIconColor: {
    if (root.dirtyRepos > 3 || root.totalModified > 20) return root.urgent
    if (root.dirtyRepos > 0) return root.warning
    if (root.hasScanned && root.scanError === "" && root.totalRepos > 0) return root.barForeground
    return Qt.darker(root.barForeground, 1.55)
  }

  // ---- State
  property string barText: "GIT: SCANNING"
  property int totalRepos: 0
  property int dirtyRepos: 0
  property int totalModified: 0
  property var repos: []
  property string expandedPath: ""
  property string filterMode: "dirty" // "dirty" or "all"
  property bool didAutoFilter: false
  property bool isLoading: false
  property bool hasScanned: false
  property string scanError: ""
  property bool scanHandled: false
  property bool showAboutModal: false
  property int selectedIndex: 0
  property bool cursorActive: false
  property string toastMessage: ""
  property bool toastIsError: false

  readonly property int maxJsonBytes: 262144
  readonly property string manifestPath: decodeURIComponent(Qt.resolvedUrl("manifest.json").toString().replace(/^file:\/\//, ""))
  readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") ? (Quickshell.env("HOME") + "/.config") : "")
  readonly property string manifestFallbackPath: root.configHome !== "" ? (root.configHome + "/omarchy/plugins/ozdil.git-radar/manifest.json") : ""

  property string pluginName: "Git Radar"
  property string pluginVersion: "1.4.0"
  property string pluginDescription: "Developer activity pulse, live git commit tracker, multi-repo status monitor, and Wayland clipboard integration for Omarchy Linux."
  property string pluginAuthor: "Ozan Özdil (ozdil)"
  property string pluginLicense: "MIT"
  property bool pluginVerified: false

  function loadManifest(rawJson) {
    try {
      if (!rawJson || String(rawJson).trim() === "") return
      var parsed = JSON.parse(rawJson)
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return
      if (typeof parsed.name === "string" && parsed.name.trim() !== "") root.pluginName = parsed.name
      if (typeof parsed.version === "string" && parsed.version.trim() !== "") root.pluginVersion = parsed.version
      if (typeof parsed.description === "string" && parsed.description.trim() !== "") root.pluginDescription = parsed.description
      if (typeof parsed.author === "string" && parsed.author.trim() !== "") root.pluginAuthor = parsed.author
      if (typeof parsed.license === "string" && parsed.license.trim() !== "") root.pluginLicense = parsed.license
      root.pluginVerified = (parsed.verified === true)
    } catch (e) {}
  }

  function safeOpenUrl(url) {
    if (typeof url !== "string") return
    if (/[\s\x00-\x1f\x7f-\x9f\xa0\u200b-\u200f\u2028-\u202e\u2066-\u2069\ufeff\\]/.test(url)) return
    if (!/^https:\/\/[a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?(?::\d{1,5})?(?:[/?#].*)?$/i.test(url)) return
    Qt.openUrlExternally(url)
  }

  function showToast(msg, isError) {
    root.toastMessage = msg
    root.toastIsError = Boolean(isError)
    toastTimer.restart()
  }

  function resolveEnginePath() {
    return decodeURIComponent(Qt.resolvedUrl("gitradar-engine").toString().replace(/^file:\/\//, ""))
  }

  readonly property var filteredRepos: {
    if (!root.repos || root.repos.length === 0) return []
    if (root.filterMode === "dirty") {
      var d = []
      for (var i = 0; i < root.repos.length; i++) {
        if (root.repos[i] && root.repos[i].dirty) d.push(root.repos[i])
      }
      return d
    }
    return root.repos
  }

  function clampCursor() {
    var len = root.filteredRepos ? root.filteredRepos.length : 0
    if (len === 0) {
      root.selectedIndex = 0
    } else if (root.selectedIndex >= len) {
      root.selectedIndex = len - 1
    } else if (root.selectedIndex < 0) {
      root.selectedIndex = 0
    }
  }

  function ensureCursorVisible() {
    if (!repoFlick || !root.cursorActive) return
    var item = repoRepeater.itemAt(root.selectedIndex)
    if (!item) return
    var pt = item.mapToItem(repoColumn, 0, 0)
    var top = pt.y
    var bottom = top + item.height
    if (top < repoFlick.contentY) {
      repoFlick.contentY = Math.max(0, top)
    } else if (bottom > repoFlick.contentY + repoFlick.height) {
      var maxY = Math.max(0, repoFlick.contentHeight - repoFlick.height)
      repoFlick.contentY = Math.min(maxY, bottom - repoFlick.height)
    }
  }

  onOpenedChanged: {
    if (root.opened) {
      root.showAboutModal = false
      root.selectedIndex = 0
      root.cursorActive = false
      if (repoFlick) repoFlick.contentY = 0
      root.refresh()
      Qt.callLater(function() { keyCatcher.forceActiveFocus() })
    }
  }

  function moveCursor(dy) {
    var len = root.filteredRepos ? root.filteredRepos.length : 0
    if (len === 0) return
    if (!root.cursorActive) {
      root.cursorActive = true
      root.selectedIndex = dy < 0 ? len - 1 : 0
      Qt.callLater(root.ensureCursorVisible)
      return
    }
    var next = root.selectedIndex + dy
    if (next < 0) next = 0
    if (next >= len) next = len - 1
    root.selectedIndex = next
    Qt.callLater(root.ensureCursorVisible)
  }

  function activateSelected() {
    if (!root.filteredRepos || root.filteredRepos.length === 0) return
    var item = root.filteredRepos[root.selectedIndex]
    if (item && item.path) {
      root.toggleExpand(item.path)
    }
  }

  function refresh() {
    if (scanProc.running) return
    root.isLoading = true
    root.scanHandled = false
    scanWatchdogTimer.restart()
    scanProc.command = [root.resolveEnginePath(), "--json"]
    scanProc.running = true
  }

  function toggleExpand(path) {
    root.expandedPath = (root.expandedPath === path ? "" : path)
  }

  function setFilter(mode) {
    if (mode !== "dirty" && mode !== "all") return
    root.filterMode = mode
    root.clampCursor()
    if (repoFlick) repoFlick.contentY = 0
  }

  function openTerminal(path) {
    if (!path || termProc.running) return
    termWatchdogTimer.restart()
    termProc.command = [root.resolveEnginePath(), "--open-terminal", path]
    termProc.running = true
  }

  function openFiles(path) {
    if (!path || filesProc.running) return
    filesWatchdogTimer.restart()
    filesProc.command = [root.resolveEnginePath(), "--open-files", path]
    filesProc.running = true
  }

  function copyPath(path) {
    if (!path || copyProc.running) return
    copyWatchdogTimer.restart()
    copyProc.command = [root.resolveEnginePath(), "--copy-path", path]
    copyProc.running = true
  }

  IpcHandler {
    target: "ozdil.git-radar"
    function open(): void { root.open() }
    function close(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): void { root.refresh() }
    function expand(path: string): void { root.toggleExpand(path) }
    function setFilter(mode: string): void { root.setFilter(mode) }
  }

  Timer {
    id: scanWatchdogTimer
    interval: 4000
    repeat: false
    onTriggered: {
      if (scanProc.running) {
        scanProc.running = false
        scanProc.kill()
      }
      root.isLoading = false
      root.hasScanned = true
      root.scanHandled = true
      root.scanError = "Repository scan timed out."
      root.barText = "GIT: TIMEOUT"
    }
  }

  Timer {
    id: termWatchdogTimer
    interval: 3000
    repeat: false
    onTriggered: {
      if (termProc.running) {
        termProc.running = false
        termProc.kill()
      }
    }
  }

  Timer {
    id: filesWatchdogTimer
    interval: 3000
    repeat: false
    onTriggered: {
      if (filesProc.running) {
        filesProc.running = false
        filesProc.kill()
      }
    }
  }

  Timer {
    id: toastTimer
    interval: 2200
    repeat: false
    onTriggered: {
      root.toastMessage = ""
      root.toastIsError = false
    }
  }

  Timer {
    id: copyWatchdogTimer
    interval: 3000
    repeat: false
    onTriggered: {
      if (copyProc.running) {
        copyProc.running = false
        copyProc.kill()
        root.showToast("Clipboard copy timed out", true)
      }
    }
  }

  Process {
    id: copyProc
    onExited: function(exitCode) {
      copyWatchdogTimer.stop()
      if (exitCode === 0) root.showToast("Path copied to clipboard", false)
      else root.showToast("Failed to copy path to clipboard", true)
    }
  }

  Process {
    id: termProc
    onExited: function(exitCode) {
      termWatchdogTimer.stop()
      if (exitCode !== 0) root.showToast("Failed to open terminal", true)
    }
  }

  Process {
    id: filesProc
    onExited: function(exitCode) {
      filesWatchdogTimer.stop()
      if (exitCode !== 0) root.showToast("Failed to open file manager", true)
    }
  }

  FileView {
    id: manifestWatcher
    path: root.manifestPath
    watchChanges: true
    atomicWrites: true
    printErrors: false
    onLoaded: root.loadManifest(text())
    onLoadFailed: {
      if (root.manifestFallbackPath !== "") manifestFallbackWatcher.reload()
    }
    onFileChanged: reload()
  }

  FileView {
    id: manifestFallbackWatcher
    path: root.manifestFallbackPath
    watchChanges: true
    atomicWrites: true
    printErrors: false
    onLoaded: root.loadManifest(text())
    onFileChanged: reload()
  }

  Process {
    id: scanProc
    onExited: function(exitCode) {
      scanWatchdogTimer.stop()
      root.isLoading = false
      if (!root.scanHandled && exitCode !== 0) {
        root.hasScanned = true
        root.scanError = "Engine binary missing or failed (exit " + exitCode + "). Build with: cargo build --release --locked"
        root.barText = "GIT: ERROR"
      }
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        scanWatchdogTimer.stop()
        root.isLoading = false
        root.hasScanned = true
        var raw = String(text || "")
        if (raw.trim() === "") {
          return
        }
        if (raw.length > root.maxJsonBytes) {
          root.scanHandled = true
          root.scanError = "Scanner output exceeded size limit."
          root.barText = "GIT: ERROR"
          return
        }
        try {
          var d = JSON.parse(raw)
          root.scanHandled = true
          root.scanError = ""
          root.totalRepos = Number(d.total_repos) || 0
          root.dirtyRepos = Number(d.dirty_repos) || 0
          root.totalModified = Number(d.total_modified) || 0
          root.repos = Array.isArray(d.repos) ? d.repos : []

          if (!root.didAutoFilter) {
            root.didAutoFilter = true
            if (root.dirtyRepos === 0 && root.filterMode === "dirty") {
              root.filterMode = "all"
            }
          }

          root.clampCursor()

          if (root.dirtyRepos > 0) {
            root.barText = "GIT: " + root.dirtyRepos + " DIRTY"
          } else {
            root.barText = "GIT: CLEAN (" + root.totalRepos + ")"
          }
        } catch (e) {
          root.scanHandled = true
          root.scanError = "Failed to parse scanner output."
          root.barText = "GIT: UNKNOWN"
        }
      }
    }
  }

  Component.onCompleted: refresh()
  Component.onDestruction: {
    scanWatchdogTimer.stop()
    termWatchdogTimer.stop()
    filesWatchdogTimer.stop()
    copyWatchdogTimer.stop()
    toastTimer.stop()
    if (scanProc.running) { scanProc.running = false; scanProc.kill() }
    if (termProc.running) { termProc.running = false; termProc.kill() }
    if (filesProc.running) { filesProc.running = false; filesProc.kill() }
    if (copyProc.running) { copyProc.running = false; copyProc.kill() }
  }

  Timer {
    interval: 15000
    running: true
    repeat: true
    onTriggered: refresh()
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\uf126"
    foreground: root.barIconColor
    tooltipText: root.scanError !== ""
      ? ("Git Radar: " + root.scanError)
      : (!root.hasScanned && root.isLoading
        ? "Git Radar: Scanning repositories..."
        : (root.dirtyRepos > 0
          ? ("Git Radar: " + root.dirtyRepos + " uncommitted repos (" + root.totalModified + " files)")
          : ("Git Radar: All " + root.totalRepos + " repositories clean")))
    onPressed: function(b) {
      if (root.opened) root.close()
      else root.open()
    }

    // Horizontal bar numeric count badge (hidden on vertical bars)
    Rectangle {
      visible: !root.vertical && root.dirtyRepos > 0
      anchors.top: parent.top
      anchors.right: parent.right
      anchors.topMargin: Style.space(2)
      anchors.rightMargin: Style.space(2)
      implicitWidth: Math.max(Style.space(13), badgeCountLabel.implicitWidth + Style.space(5))
      implicitHeight: Style.space(13)
      radius: height / 2
      color: (root.dirtyRepos > 3 || root.totalModified > 20) ? root.urgent : root.warning
      border.color: Commons.Color.popups.background
      border.width: 1

      Text {
        id: badgeCountLabel
        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: root.dirtyRepos > 99 ? "99+" : String(root.dirtyRepos)
        color: Commons.Color.background
        font.family: root.fontFamily
        font.pixelSize: Math.max(8, Math.round(Style.font.caption * 0.72))
        font.bold: true
      }
    }

    // Vertical bar compact status dot (replaces horizontal count badge)
    Rectangle {
      visible: root.vertical && root.dirtyRepos > 0
      anchors.top: parent.top
      anchors.right: parent.right
      anchors.topMargin: Style.space(4)
      anchors.rightMargin: Style.space(4)
      width: Style.space(6)
      height: Style.space(6)
      radius: width / 2
      color: (root.dirtyRepos > 3 || root.totalModified > 20) ? root.urgent : root.warning
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher

    readonly property real desiredRepoHeight: {
      if (!root.hasScanned && root.isLoading) return Style.space(92)
      if (root.scanError !== "") return Style.space(96)
      if (root.filteredRepos.length === 0) return Style.space(92)
      return Math.min(Math.max(repoColumn.implicitHeight, Style.space(92)), Style.space(420))
    }

    contentWidth: panel.fittedContentWidth(Style.space(520))
    contentHeight: panel.fittedContentHeight(
      root.showAboutModal
        ? Math.max(Style.space(260), aboutColumn.implicitHeight + Style.space(24))
        : headerArea.implicitHeight + desiredRepoHeight + footerArea.implicitHeight + panelLayout.spacing * 2,
      Style.space(620)
    )

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: {
        if (root.showAboutModal) {
          root.showAboutModal = false
        } else {
          root.close()
        }
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onMoveRequested: function(dx, dy) {
        if (root.showAboutModal) return
        if (dy !== 0) root.moveCursor(dy)
      }
      onActivateRequested: {
        if (root.showAboutModal) return
        root.activateSelected()
      }
      onTextKey: function(t) {
        if (t === "a" || t === "A") {
          root.showAboutModal = !root.showAboutModal
          return
        }
        if (root.showAboutModal) return
        if (t === "r" || t === "R") {
          root.refresh()
        } else if (t === "f" || t === "F") {
          root.setFilter(root.filterMode === "dirty" ? "all" : "dirty")
        } else if (t === "t" || t === "T") {
          if (root.filteredRepos && root.filteredRepos[root.selectedIndex]) {
            root.openTerminal(root.filteredRepos[root.selectedIndex].path)
          }
        } else if (t === "o" || t === "O") {
          if (root.filteredRepos && root.filteredRepos[root.selectedIndex]) {
            root.openFiles(root.filteredRepos[root.selectedIndex].path)
          }
        } else if (t === "c" || t === "C") {
          if (root.filteredRepos && root.filteredRepos[root.selectedIndex]) {
            root.copyPath(root.filteredRepos[root.selectedIndex].path)
          }
        }
      }

      ColumnLayout {
        id: panelLayout
        anchors.fill: parent
        visible: !root.showAboutModal
        spacing: Style.space(10)

        // ---------- Pinned Header ----------
        Column {
          id: headerArea
          Layout.fillWidth: true
          spacing: Style.space(10)

          Item {
            width: parent.width
            implicitHeight: Math.max(heroLabels.implicitHeight, heroActions.implicitHeight)

            Column {
              id: heroLabels
              anchors.left: parent.left
              anchors.right: heroActions.left
              anchors.rightMargin: Style.space(10)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              Text {
                width: parent.width
                textFormat: Text.PlainText
                text: "GIT RADAR"
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.title
                font.bold: true
                elide: Text.ElideRight
              }

              Text {
                width: parent.width
                textFormat: Text.PlainText
                text: root.scanError !== ""
                  ? "SCAN ERROR • CHECK ENGINE"
                  : (!root.hasScanned && root.isLoading
                    ? "SCANNING WORKSPACE REPOSITORIES..."
                    : ("DEVELOPER REPOSITORY PULSE • " + (root.dirtyRepos > 0 ? (root.dirtyRepos + " UNCOMMITTED") : "ALL CLEAN")))
                color: root.scanError !== "" || root.dirtyRepos > 0 ? root.urgent : root.textTertiary
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                font.letterSpacing: 1.0
                elide: Text.ElideRight
              }
            }

            RowLayout {
              id: heroActions
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(6)

              Button {
                iconText: "\udb80\udefd"
                tooltipText: "About & Imprint"
                foreground: root.foreground
                accent: root.accent
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                bordered: true
                onClicked: root.showAboutModal = !root.showAboutModal
              }

              Button {
                text: root.isLoading ? "Scanning" : "Refresh"
                iconText: "\uf021"
                foreground: root.foreground
                accent: root.accent
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                bordered: true
                enabled: !root.isLoading
                onClicked: root.refresh()
              }
            }
          }

          PanelSeparator {
            width: parent.width
            foreground: root.foreground
          }

          // ---------- Telemetry Grid ----------
          GridLayout {
            width: parent.width
            columns: 4
            columnSpacing: Style.space(16)
            rowSpacing: Style.spacing.labelGap

            Text {
              textFormat: Text.PlainText
              text: "Total Repos"
              color: root.textTertiary
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
            Text {
              textFormat: Text.PlainText
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              horizontalAlignment: Text.AlignRight
              text: String(root.totalRepos)
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              elide: Text.ElideRight
            }

            Text {
              textFormat: Text.PlainText
              text: "Dirty Repos"
              color: root.textTertiary
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
            Text {
              textFormat: Text.PlainText
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              horizontalAlignment: Text.AlignRight
              text: String(root.dirtyRepos)
              color: root.dirtyRepos > 0 ? root.urgent : root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              font.bold: root.dirtyRepos > 0
              elide: Text.ElideRight
            }

            Text {
              textFormat: Text.PlainText
              text: "Modified Files"
              color: root.textTertiary
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
            Text {
              textFormat: Text.PlainText
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              horizontalAlignment: Text.AlignRight
              text: String(root.totalModified)
              color: root.totalModified > 0 ? root.urgent : root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              font.bold: root.totalModified > 0
              elide: Text.ElideRight
            }

            Text {
              textFormat: Text.PlainText
              text: "Engine"
              color: root.textTertiary
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
            Text {
              textFormat: Text.PlainText
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              horizontalAlignment: Text.AlignRight
              text: root.scanError !== "" ? "Error" : "Native Rust"
              color: root.scanError !== "" ? root.urgent : root.accent
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              elide: Text.ElideRight
            }
          }

          PanelSeparator {
            width: parent.width
            foreground: root.foreground
          }

          // ---------- Filter Tabs Segment ----------
          RowLayout {
            width: parent.width
            spacing: Style.space(8)

            Button {
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              text: "Uncommitted (" + root.dirtyRepos + ")"
              selected: root.filterMode === "dirty"
              bordered: true
              foreground: root.dirtyRepos > 0 ? root.urgent : root.foreground
              accent: root.urgent
              fontFamily: root.fontFamily
              fontSize: Style.font.bodySmall
              horizontalPadding: Style.space(10)
              verticalPadding: Style.space(6)
              onClicked: root.setFilter("dirty")
            }

            Button {
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              text: "All Repositories (" + root.totalRepos + ")"
              selected: root.filterMode === "all"
              bordered: true
              foreground: root.foreground
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.bodySmall
              horizontalPadding: Style.space(10)
              verticalPadding: Style.space(6)
              onClicked: root.setFilter("all")
            }
          }
        }

        // ---------- Scrollable Repositories List ----------
        Flickable {
          id: repoFlick
          Layout.fillWidth: true
          Layout.fillHeight: true
          contentWidth: width
          contentHeight: repoColumn.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick
          interactive: contentHeight > height
          QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }

          Column {
            id: repoColumn
            width: repoFlick.width
            spacing: Style.space(6)

            // Loading State
            Rectangle {
              visible: !root.hasScanned && root.isLoading
              width: parent.width
              implicitHeight: Style.space(80)
              radius: Style.cornerRadius > 0 ? Style.space(6) : 0
              color: root.subtleFill

              ColumnLayout {
                anchors.centerIn: parent
                width: parent.width - Style.space(24)
                spacing: Style.space(4)

                Text {
                  Layout.fillWidth: true
                  horizontalAlignment: Text.AlignHCenter
                  textFormat: Text.PlainText
                  text: "Scanning repositories..."
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  font.bold: true
                  elide: Text.ElideRight
                }

                Text {
                  Layout.fillWidth: true
                  horizontalAlignment: Text.AlignHCenter
                  textFormat: Text.PlainText
                  text: "Checking configured workspace directories."
                  color: root.textTertiary
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }
              }
            }

            // Error State
            Rectangle {
              visible: root.scanError !== ""
              width: parent.width
              implicitHeight: errCol.implicitHeight + Style.space(20)
              radius: Style.cornerRadius > 0 ? Style.space(6) : 0
              color: Util.alpha(root.urgent, 0.1)
              border.color: Util.alpha(root.urgent, 0.5)
              border.width: 1

              ColumnLayout {
                id: errCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Style.space(12)
                spacing: Style.space(4)

                Text {
                  Layout.fillWidth: true
                  textFormat: Text.PlainText
                  text: "Scan Error"
                  color: root.urgent
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  font.bold: true
                }

                Text {
                  Layout.fillWidth: true
                  textFormat: Text.PlainText
                  wrapMode: Text.WordWrap
                  text: root.scanError
                  color: root.textSecondary
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }
            }

            // Empty State
            Rectangle {
              visible: root.hasScanned && root.scanError === "" && root.filteredRepos.length === 0
              width: parent.width
              implicitHeight: emptyCol.implicitHeight + Style.space(24)
              radius: Style.cornerRadius > 0 ? Style.space(6) : 0
              color: root.subtleFill

              ColumnLayout {
                id: emptyCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Style.space(12)
                spacing: Style.space(4)

                Text {
                  Layout.fillWidth: true
                  horizontalAlignment: Text.AlignHCenter
                  textFormat: Text.PlainText
                  text: root.totalRepos === 0
                    ? "No Git Repositories Found"
                    : "\u2714 All Repositories Clean"
                  color: root.totalRepos === 0 ? root.textSecondary : root.successColor
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  font.bold: true
                  elide: Text.ElideRight
                }

                Text {
                  Layout.fillWidth: true
                  horizontalAlignment: Text.AlignHCenter
                  textFormat: Text.PlainText
                  wrapMode: Text.WordWrap
                  text: root.totalRepos === 0
                    ? "Monitored workspace directories contain no Git repositories."
                    : "Switch to 'All Repositories' to browse monitored trees."
                  color: root.textTertiary
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }
            }

            Repeater {
              id: repoRepeater
              model: root.filteredRepos
              delegate: Rectangle {
                id: repoDelegate
                required property var modelData
                required property int index

                width: repoColumn.width
                implicitHeight: cardContent.implicitHeight + Style.space(14)
                radius: Style.cornerRadius > 0 ? Style.space(6) : 0
                clip: true

                readonly property var repoData: modelData
                readonly property string repoName: repoData ? String(repoData.name || "") : ""
                readonly property string repoPath: repoData ? String(repoData.path || "") : ""
                readonly property string repoBranch: repoData ? String(repoData.branch || "HEAD") : "HEAD"
                readonly property bool isDirty: repoData ? Boolean(repoData.dirty) : false
                readonly property int modCount: repoData ? (Number(repoData.modified_count) || 0) : 0
                readonly property int untrackedCount: repoData ? (Number(repoData.untracked_count) || 0) : 0
                readonly property int stagedCount: repoData ? (Number(repoData.staged_count) || 0) : 0
                readonly property int aheadCount: repoData ? (Number(repoData.ahead) || 0) : 0
                readonly property int behindCount: repoData ? (Number(repoData.behind) || 0) : 0
                readonly property string lastCommit: repoData ? String(repoData.last_commit || "") : ""
                readonly property string commitAuthor: repoData ? String(repoData.last_commit_author || "") : ""
                readonly property string commitTime: repoData ? String(repoData.last_commit_time || "") : ""
                readonly property var modFiles: repoData && Array.isArray(repoData.modified_files) ? repoData.modified_files : []
                readonly property bool isExpanded: root.expandedPath === repoPath
                readonly property bool isKeyboardFocused: root.cursorActive && index === root.selectedIndex

                color: isKeyboardFocused
                  ? root.selectedFill
                  : (isDirty
                    ? Util.alpha(root.urgent, isExpanded ? 0.14 : 0.08)
                    : (isExpanded ? root.selectedFill : (headerMouse.containsMouse ? root.hoverFill : root.subtleFill)))
                border.color: isKeyboardFocused
                  ? root.accent
                  : (isExpanded
                    ? (isDirty ? root.urgent : root.accent)
                    : (isDirty ? Util.alpha(root.urgent, 0.4) : "transparent"))
                border.width: (isExpanded || isDirty || isKeyboardFocused) ? 1 : 0

                Column {
                  id: cardContent
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.leftMargin: Style.space(12)
                  anchors.rightMargin: Style.space(12)
                  spacing: Style.space(8)

                  // Header Row (Clickable)
                  Item {
                    width: parent.width
                    implicitHeight: headerRow.implicitHeight

                    MouseArea {
                      id: headerMouse
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: {
                        root.selectedIndex = repoDelegate.index
                        root.toggleExpand(repoDelegate.repoPath)
                      }
                    }

                    RowLayout {
                      id: headerRow
                      anchors.fill: parent
                      spacing: Style.space(10)

                      Text {
                        textFormat: Text.PlainText
                        text: repoDelegate.isDirty ? "\uf126" : "\uf07b"
                        color: repoDelegate.isDirty ? root.urgent : root.accent
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.title
                        Layout.alignment: Qt.AlignVCenter
                      }

                      ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: Style.space(2)

                        RowLayout {
                          Layout.fillWidth: true
                          Layout.minimumWidth: 0
                          spacing: Style.space(6)

                          Text {
                            Layout.fillWidth: false
                            Layout.maximumWidth: Math.max(Style.space(80), parent.width * 0.6)
                            textFormat: Text.PlainText
                            text: repoDelegate.repoName
                            color: root.foreground
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.bodySmall
                            font.bold: true
                            elide: Text.ElideRight
                          }

                          Text {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            textFormat: Text.PlainText
                            text: "[" + repoDelegate.repoBranch + "]"
                            color: root.textTertiary
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.caption
                            elide: Text.ElideRight
                          }
                        }

                        Text {
                          Layout.fillWidth: true
                          Layout.minimumWidth: 0
                          textFormat: Text.PlainText
                          text: repoDelegate.isDirty
                            ? (repoDelegate.modCount + (repoDelegate.modCount === 1 ? " file modified" : " files modified") + (repoDelegate.untrackedCount > 0 ? " (" + repoDelegate.untrackedCount + " untracked)" : ""))
                            : ("Clean • " + (repoDelegate.commitTime ? repoDelegate.commitTime : "Up to date"))
                          color: repoDelegate.isDirty ? root.urgent : root.textTertiary
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                          elide: Text.ElideRight
                        }
                      }

                      // Status Badge
                      Rectangle {
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: badgeText.implicitWidth + Style.space(12)
                        implicitHeight: Style.space(20)
                        radius: Style.cornerRadius > 0 ? Style.space(3) : 0
                        color: Util.alpha(repoDelegate.isDirty ? root.urgent : root.successColor, 0.16)
                        border.color: repoDelegate.isDirty ? root.urgent : root.successColor
                        border.width: 1

                        Text {
                          id: badgeText
                          anchors.centerIn: parent
                          textFormat: Text.PlainText
                          text: repoDelegate.isDirty ? "DIRTY" : "CLEAN"
                          color: repoDelegate.isDirty ? root.urgent : root.successColor
                          font.family: root.fontFamily
                          font.pixelSize: Math.round(Style.font.caption * 0.9)
                          font.bold: true
                        }
                      }

                      // Chevron Indicator
                      Text {
                        textFormat: Text.PlainText
                        text: repoDelegate.isExpanded ? "\uf0d7" : "\uf105"
                        color: repoDelegate.isExpanded ? (repoDelegate.isDirty ? root.urgent : root.accent) : root.textTertiary
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.bodySmall
                        Layout.alignment: Qt.AlignVCenter
                      }
                    }
                  }

                  // Expanded Details Container
                  Column {
                    visible: repoDelegate.isExpanded
                    width: parent.width
                    spacing: Style.space(8)

                    Rectangle {
                      width: parent.width
                      height: 1
                      color: Util.alpha(root.foreground, 0.12)
                    }

                    Column {
                      width: parent.width
                      spacing: Style.space(3)

                      Text {
                        width: parent.width
                        textFormat: Text.PlainText
                        text: "Path: " + repoDelegate.repoPath
                        color: root.textTertiary
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        elide: Text.ElideMiddle
                      }

                      Text {
                        width: parent.width
                        textFormat: Text.PlainText
                        text: "Last: " + repoDelegate.lastCommit + (repoDelegate.commitAuthor ? (" (" + repoDelegate.commitAuthor + ")") : "")
                        color: root.textSecondary
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        elide: Text.ElideRight
                      }

                      Text {
                        width: parent.width
                        textFormat: Text.PlainText
                        text: "Sync: " + (repoDelegate.aheadCount > 0 || repoDelegate.behindCount > 0
                          ? ("\u2191 " + repoDelegate.aheadCount + " ahead • \u2193 " + repoDelegate.behindCount + " behind")
                          : "Synchronized with remote")
                        color: (repoDelegate.aheadCount > 0 || repoDelegate.behindCount > 0) ? root.warning : root.textTertiary
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        elide: Text.ElideRight
                      }
                    }

                    // Modified Files List
                    Column {
                      visible: repoDelegate.isDirty && repoDelegate.modFiles.length > 0
                      width: parent.width
                      spacing: Style.space(4)

                      Text {
                        textFormat: Text.PlainText
                        text: "CHANGES (" + repoDelegate.modCount + "):"
                        color: root.urgent
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }

                      Repeater {
                        model: repoDelegate.modFiles
                        delegate: RowLayout {
                          required property var modelData
                          width: parent.width
                          spacing: Style.space(6)

                          readonly property string fileLine: String(modelData || "")
                          readonly property bool isNew: fileLine.indexOf("[NEW]") === 0
                          readonly property bool isDel: fileLine.indexOf("[DEL]") === 0
                          readonly property bool isStg: fileLine.indexOf("[STG]") === 0 || fileLine.indexOf("[ADD]") === 0
                          readonly property bool isConf: fileLine.indexOf("[CNF]") === 0
                          readonly property color tagColor: (isDel || isConf)
                            ? root.urgent
                            : (isNew ? root.accent : (isStg ? root.successColor : root.warning))

                          Text {
                            textFormat: Text.PlainText
                            text: "•"
                            color: tagColor
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.caption
                          }

                          Text {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            textFormat: Text.PlainText
                            text: fileLine
                            color: tagColor
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.caption
                            elide: Text.ElideRight
                          }
                        }
                      }
                    }

                    // Action Buttons Row
                    RowLayout {
                      width: parent.width
                      spacing: Style.space(8)

                      Button {
                        text: "Terminal"
                        iconText: "\uf120"
                        bordered: true
                        foreground: root.foreground
                        accent: root.accent
                        fontFamily: root.fontFamily
                        fontSize: Style.font.caption
                        horizontalPadding: Style.space(10)
                        verticalPadding: Style.space(4)
                        onClicked: root.openTerminal(repoDelegate.repoPath)
                      }

                      Button {
                        text: "Files"
                        iconText: "\uf07b"
                        bordered: true
                        foreground: root.foreground
                        accent: root.accent
                        fontFamily: root.fontFamily
                        fontSize: Style.font.caption
                        horizontalPadding: Style.space(10)
                        verticalPadding: Style.space(4)
                        onClicked: root.openFiles(repoDelegate.repoPath)
                      }

                      Button {
                        text: "Copy Path"
                        iconText: "\uf0c5"
                        bordered: true
                        foreground: root.foreground
                        accent: root.accent
                        fontFamily: root.fontFamily
                        fontSize: Style.font.caption
                        horizontalPadding: Style.space(10)
                        verticalPadding: Style.space(4)
                        onClicked: root.copyPath(repoDelegate.repoPath)
                      }

                      Item { Layout.fillWidth: true }
                    }
                  }
                }
              }
            }
          }
        }

        // ---------- Pinned Footer ----------
        Column {
          id: footerArea
          Layout.fillWidth: true
          spacing: Style.space(6)

          PanelSeparator {
            width: parent.width
            foreground: root.foreground
          }

          Text {
            width: parent.width
            textFormat: Text.PlainText
            horizontalAlignment: Text.AlignHCenter
            text: "j/k move · enter expand · r refresh · f filter · t term · o files · c copy · a about"
            color: root.textTertiary
            font.family: root.fontFamily
            font.pixelSize: Math.max(9, Math.round(Style.font.caption * 0.9))
            elide: Text.ElideRight
          }
        }
      }

      // ---------- About & Imprint Modal Overlay ----------
      Rectangle {
        id: aboutOverlay
        anchors.fill: parent
        visible: root.showAboutModal
        color: Util.alpha(Commons.Color.popups.background, 0.97)
        radius: Style.cornerRadius
        clip: true
        z: 99

        MouseArea {
          anchors.fill: parent
          // Block underlying clicks
        }

        Flickable {
          id: aboutFlick
          anchors.fill: parent
          anchors.margins: Style.space(12)
          contentWidth: width
          contentHeight: aboutColumn.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick
          interactive: contentHeight > height
          QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }

          Column {
            id: aboutColumn
            width: aboutFlick.width
            spacing: Style.space(12)

            RowLayout {
              width: parent.width
              spacing: Style.space(8)

              Text {
                id: aboutTitleText
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                text: root.pluginName
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.title
                font.bold: true
                elide: Text.ElideRight
              }

              Rectangle {
                visible: root.pluginVerified
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: verifBadgeText.implicitWidth + Style.space(8)
                implicitHeight: Style.space(18)
                radius: Style.space(4)
                color: Util.alpha(root.successColor, 0.18)
                border.color: root.successColor
                border.width: 1

                Text {
                  id: verifBadgeText
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: "VERIFIED"
                  font.family: root.fontFamily
                  font.pixelSize: Math.max(9, Style.font.caption - 2)
                  font.bold: true
                  color: root.successColor
                }
              }

              Button {
                id: closeAboutBtn
                text: "\udb80\udd56"
                tooltipText: "Close"
                bordered: true
                foreground: root.foreground
                accent: root.accent
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                onClicked: root.showAboutModal = false
              }
            }

            GridLayout {
              width: parent.width
              columns: 2
              columnSpacing: Style.space(12)
              rowSpacing: Style.space(4)

              Text {
                textFormat: Text.PlainText
                text: "Version"
                color: root.textTertiary
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
              Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                text: root.pluginVersion
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
              }

              Text {
                textFormat: Text.PlainText
                text: "Author"
                color: root.textTertiary
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
              Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                text: root.pluginAuthor
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
              }

              Text {
                textFormat: Text.PlainText
                text: "License"
                color: root.textTertiary
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
              Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                text: root.pluginLicense
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
              }
            }

            Text {
              width: parent.width
              textFormat: Text.PlainText
              wrapMode: Text.WordWrap
              text: root.pluginDescription
              color: root.textSecondary
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              lineHeight: 1.3
            }

            PanelSeparator {
              width: parent.width
              foreground: root.foreground
            }

            Button {
              width: parent.width
              text: "GitHub / Source"
              iconText: "\udb80\udea4"
              tooltipText: "github.com/ozdil/omarchy-git-radar"
              bordered: true
              foreground: root.foreground
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              onClicked: root.safeOpenUrl("https://github.com/ozdil/omarchy-git-radar")
            }

            Button {
              width: parent.width
              text: "Buy Me a Coffee"
              iconText: "\udb80\udd76"
              tooltipText: "buymeacoffee.com/ozdil"
              foreground: "#000000"
              accent: "#000000"
              background: "#FFDD00"
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              onClicked: root.safeOpenUrl("https://buymeacoffee.com/ozdil")
            }
          }
        }
      }

      // ---------- Toast Notification Banner Overlay ----------
      Rectangle {
        id: toastNotification
        visible: root.toastMessage.length > 0
        z: 110
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Style.space(16)
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(parent.width - Style.space(24), toastIcon.implicitWidth + toastLabel.implicitWidth + Style.space(36))
        implicitHeight: Style.space(32)
        radius: Style.cornerRadius > 0 ? Style.space(6) : 0
        color: Util.alpha(Commons.Color.popups.background, 0.96)
        border.color: root.toastIsError ? root.urgent : root.accent
        border.width: 1

        RowLayout {
          id: toastRow
          anchors.fill: parent
          anchors.leftMargin: Style.space(12)
          anchors.rightMargin: Style.space(12)
          spacing: Style.space(8)

          Text {
            id: toastIcon
            textFormat: Text.PlainText
            text: root.toastIsError ? "\uf071" : "\uf00c"
            color: root.toastIsError ? root.urgent : root.successColor
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }

          Text {
            id: toastLabel
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            textFormat: Text.PlainText
            text: root.toastMessage
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: true
            elide: Text.ElideRight
          }
        }
      }
    }
  }
}
