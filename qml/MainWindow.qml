import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import "theme"

Item {
    id: root

    property int totalRepos: 0
    property int dirtyRepos: 0
    property int totalModified: 0
    property var repos: []
    property string filterMode: "all" // "all" or "dirty"
    property string searchQuery: ""
    property string expandedPath: ""
    property bool isLoading: false
    property bool hasScanned: false
    property bool scanHandled: false
    property string scanError: ""
    property string toastMessage: ""
    property bool toastIsError: false

    readonly property int maxJsonBytes: 262144
    readonly property string enginePath: {
        var base = decodeURIComponent(Qt.resolvedUrl(".").toString().replace(/^file:\/\//, ""));
        var parent = base.replace(/\/qml\/?$/, "").replace(/\/$/, "");
        return parent + "/gitradar-engine";
    }

    readonly property var displayRepos: {
        if (!root.repos || root.repos.length === 0) return [];
        var list = [];
        var query = root.searchQuery.toLowerCase().trim();
        for (var i = 0; i < root.repos.length; i++) {
            var r = root.repos[i];
            if (!r) continue;
            if (root.filterMode === "dirty" && !r.dirty) continue;
            if (query.length > 0) {
                var nameMatch = String(r.name || "").toLowerCase().indexOf(query) !== -1;
                var branchMatch = String(r.branch || "").toLowerCase().indexOf(query) !== -1;
                if (!nameMatch && !branchMatch) continue;
            }
            list.push(r);
        }
        return list;
    }

    function refresh() {
        if (scanProc.running) return;
        root.isLoading = true;
        root.scanHandled = false;
        scanWatchdog.restart();
        scanProc.command = [root.enginePath, "--json"];
        scanProc.running = true;
    }

    function showToast(msg, isError) {
        root.toastMessage = msg;
        root.toastIsError = Boolean(isError);
        toastTimer.restart();
    }

    function openTerminal(path) {
        if (!path || termProc.running) return;
        termWatchdog.restart();
        termProc.command = [root.enginePath, "--open-terminal", path];
        termProc.running = true;
    }

    function openFileManager(path) {
        if (!path || filesProc.running) return;
        filesWatchdog.restart();
        filesProc.command = [root.enginePath, "--open-files", path];
        filesProc.running = true;
    }

    function copyPath(path) {
        if (!path || copyProc.running) return;
        copyWatchdog.restart();
        copyProc.command = [root.enginePath, "--copy-path", path];
        copyProc.running = true;
    }

    Timer {
        id: toastTimer
        interval: 2200
        repeat: false
        onTriggered: {
            root.toastMessage = "";
            root.toastIsError = false;
        }
    }

    Timer {
        id: scanWatchdog
        interval: 8000
        repeat: false
        onTriggered: {
            if (scanProc.running) {
                scanProc.running = false;
                scanProc.kill();
            }
            root.isLoading = false;
            root.hasScanned = true;
            root.scanHandled = true;
            root.scanError = "Repository scan timed out.";
        }
    }

    Timer {
        id: copyWatchdog
        interval: 3000
        repeat: false
        onTriggered: {
            if (copyProc.running) {
                copyProc.running = false;
                copyProc.kill();
                root.showToast("Clipboard copy timed out", true);
            }
        }
    }

    Timer {
        id: termWatchdog
        interval: 3000
        repeat: false
        onTriggered: {
            if (termProc.running) {
                termProc.running = false;
                termProc.kill();
            }
        }
    }

    Timer {
        id: filesWatchdog
        interval: 3000
        repeat: false
        onTriggered: {
            if (filesProc.running) {
                filesProc.running = false;
                filesProc.kill();
            }
        }
    }

    Process {
        id: scanProc
        onExited: function(exitCode) {
            scanWatchdog.stop();
            root.isLoading = false;
            if (!root.scanHandled && exitCode !== 0) {
                root.hasScanned = true;
                root.scanError = "Engine binary missing or failed (exit " + exitCode + ").";
            }
        }
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                scanWatchdog.stop();
                root.isLoading = false;
                root.hasScanned = true;
                var raw = String(text || "");
                if (raw.trim() === "") return;
                if (raw.length > root.maxJsonBytes) {
                    root.scanHandled = true;
                    root.scanError = "Scanner output exceeded size limit.";
                    return;
                }
                try {
                    var data = JSON.parse(raw);
                    root.scanHandled = true;
                    root.scanError = "";
                    root.totalRepos = Number(data.total_repos) || 0;
                    root.dirtyRepos = Number(data.dirty_repos) || 0;
                    root.totalModified = Number(data.total_modified) || 0;
                    root.repos = Array.isArray(data.repos) ? data.repos : [];
                } catch (e) {
                    root.scanHandled = true;
                    root.scanError = "Failed to parse scanner output.";
                }
            }
        }
    }

    Process {
        id: copyProc
        onExited: function(exitCode) {
            copyWatchdog.stop();
            if (exitCode === 0) root.showToast("Path copied to clipboard", false);
            else root.showToast("Failed to copy path to clipboard", true);
        }
    }

    Process {
        id: termProc
        onExited: function(exitCode) {
            termWatchdog.stop();
            if (exitCode !== 0) root.showToast("Failed to open terminal", true);
        }
    }

    Process {
        id: filesProc
        onExited: function(exitCode) {
            filesWatchdog.stop();
            if (exitCode !== 0) root.showToast("Failed to open file manager", true);
        }
    }

    Component.onCompleted: refresh()
    Component.onDestruction: {
        scanWatchdog.stop();
        copyWatchdog.stop();
        termWatchdog.stop();
        filesWatchdog.stop();
        toastTimer.stop();
        if (scanProc.running) { scanProc.running = false; scanProc.kill(); }
        if (copyProc.running) { copyProc.running = false; copyProc.kill(); }
        if (termProc.running) { termProc.running = false; termProc.kill(); }
        if (filesProc.running) { filesProc.running = false; filesProc.kill(); }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 14

        // Header Bar
        Rectangle {
            Layout.fillWidth: true
            height: 64
            radius: Theme.radiusMd
            color: Theme.bgSurface
            border.color: Theme.border
            border.width: 1

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                spacing: 12

                Text {
                    textFormat: Text.PlainText
                    text: Theme.iconGit
                    font.family: Theme.iconFont
                    font.pixelSize: 22
                    color: Theme.accent
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 2

                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: "GIT RADAR"
                        font.family: Theme.fontFamily
                        font.pixelSize: 15
                        font.bold: true
                        color: Theme.textMain
                        elide: Text.ElideRight
                    }
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: "Repository Tracker & Workspace Activity Radar"
                        font.family: Theme.fontFamily
                        font.pixelSize: 11
                        color: Theme.textMuted
                        elide: Text.ElideRight
                    }
                }

                // Quick Stat Chips
                Rectangle {
                    height: 32
                    implicitWidth: statRow.implicitWidth + 20
                    radius: Theme.radiusSm
                    color: Theme.bgCard
                    border.color: Theme.border
                    border.width: 1

                    RowLayout {
                        id: statRow
                        anchors.centerIn: parent
                        spacing: 10

                        Text {
                            textFormat: Text.PlainText
                            text: root.totalRepos + " Repos"
                            font.family: Theme.monoFont
                            font.pixelSize: 11
                            color: Theme.textMain
                        }
                        Rectangle { width: 1; height: 14; color: Theme.border }
                        Text {
                            textFormat: Text.PlainText
                            text: root.dirtyRepos + " Modified"
                            font.family: Theme.monoFont
                            font.pixelSize: 11
                            font.bold: root.dirtyRepos > 0
                            color: root.dirtyRepos > 0 ? Theme.accentWarning : Theme.accentSuccess
                        }
                        Rectangle { width: 1; height: 14; color: Theme.border }
                        Text {
                            textFormat: Text.PlainText
                            text: root.totalModified + " Files"
                            font.family: Theme.monoFont
                            font.pixelSize: 11
                            color: Theme.textMuted
                        }
                    }
                }

                // Refresh Button
                Rectangle {
                    width: 36
                    height: 36
                    radius: Theme.radiusSm
                    color: refreshArea.containsMouse ? Theme.bgCardHover : Theme.bgCard
                    border.color: Theme.border
                    border.width: 1
                    opacity: root.isLoading ? 0.6 : 1.0

                    Text {
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: Theme.iconRefresh
                        font.family: Theme.iconFont
                        font.pixelSize: 14
                        color: Theme.textMain
                    }

                    MouseArea {
                        id: refreshArea
                        anchors.fill: parent
                        enabled: !root.isLoading
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.refresh()
                    }
                }
            }
        }

        // Filter and Search Toolbar
        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            // Filter Tabs
            Rectangle {
                height: 34
                implicitWidth: tabRow.implicitWidth + 8
                radius: Theme.radiusSm
                color: Theme.bgSurface
                border.color: Theme.border
                border.width: 1

                RowLayout {
                    id: tabRow
                    anchors.centerIn: parent
                    spacing: 4

                    Rectangle {
                        implicitWidth: Math.max(88, allTabLabel.implicitWidth + 20)
                        height: 26
                        radius: Theme.radiusSm
                        color: root.filterMode === "all" ? Theme.bgCardHover : "transparent"

                        Text {
                            id: allTabLabel
                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: "All (" + root.totalRepos + ")"
                            font.family: Theme.fontFamily
                            font.pixelSize: 11
                            font.bold: root.filterMode === "all"
                            color: root.filterMode === "all" ? Theme.textMain : Theme.textMuted
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.filterMode = "all"
                        }
                    }

                    Rectangle {
                        implicitWidth: Math.max(100, dirtyTabLabel.implicitWidth + 20)
                        height: 26
                        radius: Theme.radiusSm
                        color: root.filterMode === "dirty" ? Theme.bgCardHover : "transparent"

                        Text {
                            id: dirtyTabLabel
                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: "Dirty (" + root.dirtyRepos + ")"
                            font.family: Theme.fontFamily
                            font.pixelSize: 11
                            font.bold: root.filterMode === "dirty"
                            color: root.filterMode === "dirty"
                                ? (root.dirtyRepos > 0 ? Theme.accentWarning : Theme.textMain)
                                : Theme.textMuted
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.filterMode = "dirty"
                        }
                    }
                }
            }

            // Search Bar
            Rectangle {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                height: 34
                radius: Theme.radiusSm
                color: Theme.bgSurface
                border.color: searchInput.activeFocus ? Theme.borderLight : Theme.border
                border.width: 1

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8

                    Text {
                        textFormat: Text.PlainText
                        text: Theme.iconSearch
                        font.family: Theme.iconFont
                        font.pixelSize: 13
                        color: Theme.textMuted
                    }

                    TextInput {
                        id: searchInput
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        font.family: Theme.fontFamily
                        font.pixelSize: 12
                        color: Theme.textMain
                        clip: true
                        onTextChanged: root.searchQuery = text
                        Keys.onEscapePressed: searchInput.text = ""

                        Text {
                            anchors.fill: parent
                            textFormat: Text.PlainText
                            text: "Filter repositories by name or branch..."
                            font.family: Theme.fontFamily
                            font.pixelSize: 12
                            color: Theme.textDim
                            visible: !searchInput.text && !searchInput.activeFocus
                            elide: Text.ElideRight
                        }
                    }
                }
            }
        }

        // Repository List
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radiusMd
            color: Theme.bgSurface
            border.color: Theme.border
            border.width: 1
            clip: true

            ListView {
                id: repoListView
                anchors.fill: parent
                anchors.margins: 8
                spacing: 8
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: root.displayRepos
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                delegate: Rectangle {
                    id: repoCard
                    required property var modelData
                    readonly property var repo: modelData
                    readonly property string repoPath: repo ? String(repo.path || "") : ""
                    readonly property string repoName: repo ? String(repo.name || "") : ""
                    readonly property string repoBranch: repo ? String(repo.branch || "HEAD") : "HEAD"
                    readonly property bool isDirty: repo ? Boolean(repo.dirty) : false
                    readonly property string commitText: {
                        if (!repo) return "";
                        var c = String(repo.last_commit || "");
                        var t = String(repo.last_commit_time || "");
                        return t !== "" ? (c + " (" + t + ")") : c;
                    }
                    readonly property var modFiles: repo && Array.isArray(repo.modified_files) ? repo.modified_files : []
                    property bool expanded: root.expandedPath === repoPath

                    width: repoListView.width
                    implicitHeight: expanded ? (cardLayout.implicitHeight + 24) : 52
                    height: implicitHeight
                    radius: Theme.radiusSm
                    clip: true
                    color: isDirty
                        ? (cardHover.containsMouse ? Theme.bgCardHover : Theme.bgCard)
                        : (cardHover.containsMouse ? Theme.bgCard : "transparent")
                    border.color: isDirty ? Theme.borderLight : Theme.border
                    border.width: 1

                    MouseArea {
                        id: cardHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.expandedPath = (root.expandedPath === repoCard.repoPath ? "" : repoCard.repoPath);
                        }
                    }

                    ColumnLayout {
                        id: cardLayout
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 12
                        spacing: 8

                        // Top Header Row
                        RowLayout {
                            id: headerRow
                            Layout.fillWidth: true
                            spacing: 12

                            Text {
                                textFormat: Text.PlainText
                                text: repoCard.isDirty ? Theme.iconAlert : Theme.iconClean
                                font.family: Theme.iconFont
                                font.pixelSize: 14
                                color: repoCard.isDirty ? Theme.accentWarning : Theme.accentSuccess
                            }

                            Text {
                                Layout.maximumWidth: 220
                                textFormat: Text.PlainText
                                text: repoCard.repoName
                                font.family: Theme.monoFont
                                font.pixelSize: 13
                                font.bold: true
                                color: Theme.textMain
                                elide: Text.ElideRight
                            }

                            // Branch Badge
                            Rectangle {
                                height: 20
                                implicitWidth: Math.min(160, branchIconText.implicitWidth + branchNameText.implicitWidth + 20)
                                radius: 3
                                color: Theme.bgDark
                                border.color: Theme.border
                                border.width: 1
                                clip: true

                                RowLayout {
                                    id: branchRow
                                    anchors.fill: parent
                                    anchors.leftMargin: 6
                                    anchors.rightMargin: 6
                                    spacing: 4

                                    Text {
                                        id: branchIconText
                                        textFormat: Text.PlainText
                                        text: Theme.iconBranch
                                        font.family: Theme.iconFont
                                        font.pixelSize: 10
                                        color: Theme.accent
                                    }
                                    Text {
                                        id: branchNameText
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        textFormat: Text.PlainText
                                        text: repoCard.repoBranch
                                        font.family: Theme.monoFont
                                        font.pixelSize: 10
                                        color: Theme.textMain
                                        elide: Text.ElideRight
                                    }
                                }
                            }

                            // Commit Info
                            Text {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                textFormat: Text.PlainText
                                text: repoCard.commitText
                                font.family: Theme.fontFamily
                                font.pixelSize: 11
                                color: Theme.textMuted
                                elide: Text.ElideRight
                            }

                            // Action: Open in Terminal
                            Rectangle {
                                width: 28
                                height: 28
                                radius: Theme.radiusSm
                                color: termBtnArea.containsMouse ? Theme.bgCardHover : Theme.bgDark
                                border.color: Theme.border
                                border.width: 1

                                Text {
                                    anchors.centerIn: parent
                                    textFormat: Text.PlainText
                                    text: Theme.iconTerminal
                                    font.family: Theme.iconFont
                                    font.pixelSize: 12
                                    color: Theme.textMain
                                }

                                MouseArea {
                                    id: termBtnArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.openTerminal(repoCard.repoPath)
                                }
                            }

                            // Action: Open in File Manager
                            Rectangle {
                                width: 28
                                height: 28
                                radius: Theme.radiusSm
                                color: filesBtnArea.containsMouse ? Theme.bgCardHover : Theme.bgDark
                                border.color: Theme.border
                                border.width: 1

                                Text {
                                    anchors.centerIn: parent
                                    textFormat: Text.PlainText
                                    text: Theme.iconFolder
                                    font.family: Theme.iconFont
                                    font.pixelSize: 12
                                    color: Theme.textMain
                                }

                                MouseArea {
                                    id: filesBtnArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.openFileManager(repoCard.repoPath)
                                }
                            }

                            // Action: Copy Repository Path
                            Rectangle {
                                width: 28
                                height: 28
                                radius: Theme.radiusSm
                                color: copyBtnArea.containsMouse ? Theme.bgCardHover : Theme.bgDark
                                border.color: Theme.border
                                border.width: 1

                                Text {
                                    anchors.centerIn: parent
                                    textFormat: Text.PlainText
                                    text: Theme.iconCopy
                                    font.family: Theme.iconFont
                                    font.pixelSize: 12
                                    color: Theme.textMain
                                }

                                MouseArea {
                                    id: copyBtnArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.copyPath(repoCard.repoPath)
                                }
                            }
                        }

                        // Expanded Modified Files Details
                        ColumnLayout {
                            id: fileListCol
                            Layout.fillWidth: true
                            visible: repoCard.expanded
                            spacing: 4

                            Rectangle {
                                Layout.fillWidth: true
                                height: 1
                                color: Theme.border
                            }

                            Text {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: "Path: " + repoCard.repoPath
                                font.family: Theme.monoFont
                                font.pixelSize: 11
                                color: Theme.textMuted
                                elide: Text.ElideMiddle
                            }

                            Repeater {
                                model: repoCard.modFiles
                                delegate: RowLayout {
                                    required property var modelData
                                    readonly property string entry: String(modelData || "")
                                    readonly property bool isNew: entry.indexOf("[NEW]") === 0
                                    readonly property bool isDel: entry.indexOf("[DEL]") === 0 || entry.indexOf("[CNF]") === 0
                                    readonly property bool isStg: entry.indexOf("[STG]") === 0 || entry.indexOf("[ADD]") === 0
                                    Layout.fillWidth: true
                                    spacing: 8

                                    Text {
                                        textFormat: Text.PlainText
                                        text: Theme.iconDiff
                                        font.family: Theme.iconFont
                                        font.pixelSize: 11
                                        color: isDel
                                            ? Theme.accentDanger
                                            : (isStg ? Theme.accentSuccess : (isNew ? Theme.accent : Theme.accentWarning))
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        textFormat: Text.PlainText
                                        text: entry
                                        font.family: Theme.monoFont
                                        font.pixelSize: 11
                                        color: Theme.textMain
                                        elide: Text.ElideRight
                                    }
                                }
                            }
                        }
                    }
                }

                // Loading / Error / Empty State
                Text {
                    anchors.centerIn: parent
                    width: parent.width - 32
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                    visible: root.displayRepos.length === 0
                    text: (!root.hasScanned && root.isLoading)
                        ? "Scanning workspace repositories..."
                        : (root.scanError !== ""
                            ? ("Error: " + root.scanError)
                            : (root.totalRepos === 0
                                ? "No Git repositories detected in configured workspace directories."
                                : (root.filterMode === "dirty" && root.searchQuery.trim() === ""
                                    ? "No modified repositories detected - all workspaces clean."
                                    : "No repositories matching search criteria.")))
                    font.family: Theme.fontFamily
                    font.pixelSize: 13
                    color: root.scanError !== "" ? Theme.accentDanger : Theme.textMuted
                }
            }
        }
    }

    // Toast Notification Banner Overlay
    Rectangle {
        id: toastBanner
        visible: root.toastMessage.length > 0
        z: 99
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 24
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(parent.width - 32, toastIcon.implicitWidth + toastText.implicitWidth + 40)
        implicitHeight: 34
        radius: Theme.radiusSm
        color: Theme.bgCard
        border.color: root.toastIsError ? Theme.accentDanger : Theme.accent
        border.width: 1

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: 8

            Text {
                id: toastIcon
                textFormat: Text.PlainText
                text: root.toastIsError ? Theme.iconAlert : Theme.iconCheck
                font.family: Theme.iconFont
                font.pixelSize: 12
                color: root.toastIsError ? Theme.accentDanger : Theme.accentSuccess
            }

            Text {
                id: toastText
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                text: root.toastMessage
                font.family: Theme.fontFamily
                font.pixelSize: 12
                font.bold: true
                color: Theme.textMain
                elide: Text.ElideRight
            }
        }
    }
}
