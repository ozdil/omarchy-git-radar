pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root

    readonly property string homeDir: Quickshell.env("HOME") || ""
    readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || (homeDir !== "" ? (homeDir + "/.local/state") : "")
    readonly property string omarchyStateDir: stateHome !== "" ? (stateHome + "/omarchy/current") : ""

    // Active Omarchy Theme Information
    property string themeName: "monotone"
    property bool isDarkTheme: true

    // Dynamic Color Palette (reactive live bindings)
    property color bgDark: "#0a0a0a"
    property color bgBase: "#111111"
    property color bgSurface: "#1a1a1a"
    property color bgCard: "#222222"
    property color bgCardHover: "#2c2c2c"
    property color border: "#333333"
    property color borderLight: "#444444"

    property color textMain: "#e5e5e5"
    property color textMuted: "#888888"
    property color textDim: "#555555"

    property color accent: "#b8b8b8"
    property color accentHover: "#cccccc"
    property color accentSuccess: "#a6da95"
    property color accentWarning: "#eed49f"
    property color accentDanger: "#ed8796"

    // UI Radii and Spacing
    readonly property int radiusSm: 4
    readonly property int radiusMd: 8
    readonly property int radiusLg: 12

    // Mandatory Typography Standard (single font family)
    readonly property string fontFamily: "JetBrainsMono Nerd Font"
    readonly property string monoFont: "JetBrainsMono Nerd Font"
    readonly property string iconFont: "JetBrainsMono Nerd Font"

    // Themeable Monochrome Icons (Unicode Font Glyph Standard - Zero Emoji Policy)
    readonly property string iconGit: "\uf408"
    readonly property string iconBranch: "\uf126"
    readonly property string iconFolder: "\uf07b"
    readonly property string iconTerminal: "\uf120"
    readonly property string iconRefresh: "\uf021"
    readonly property string iconCheck: "\uf00c"
    readonly property string iconAlert: "\uf071"
    readonly property string iconModified: "\uf044"
    readonly property string iconStaged: "\uf055"
    readonly property string iconUntracked: "\uf128"
    readonly property string iconClean: "\uf058"
    readonly property string iconSearch: "\uf002"
    readonly property string iconExternal: "\uf08e"
    readonly property string iconClock: "\uf017"
    readonly property string iconFilter: "\uf0b0"
    readonly property string iconDiff: "\uf440"
    readonly property string iconCopy: "\uf0c5"

    property string lastLoadedRaw: ""

    function toColor(value, fallback) {
        if (value !== undefined && value !== null && String(value).trim() !== "") {
            try {
                return Qt.color(String(value).trim())
            } catch (e) {}
        }
        return Qt.color(fallback)
    }

    function loadColors(raw) {
        if (!raw || String(raw).trim().length === 0 || raw === lastLoadedRaw) return
        lastLoadedRaw = raw

        var dict = {}
        var lines = String(raw).split("\n")
        for (var i = 0; i < lines.length; i++) {
            var line = lines[i].trim()
            if (!line || line.charAt(0) === "#") continue
            var match = line.match(/^([A-Za-z0-9_-]+)\s*=\s*(?:"([^"\r\n]*)"|'([^'\r\n]*)'|([^#\r\n]+?))\s*(?:#.*)?$/)
            if (match) {
                var val = match[2] !== undefined ? match[2] : (match[3] !== undefined ? match[3] : match[4])
                if (val !== undefined) {
                    dict[match[1].toLowerCase()] = val.trim()
                }
            }
        }

        var rawMode = (dict["mode"] || "").toLowerCase()
        var bgProbe = toColor(dict["background"] || dict["bg"], "#111111")
        if (rawMode === "light") {
            root.isDarkTheme = false
        } else if (rawMode === "dark") {
            root.isDarkTheme = true
        } else {
            var luminance = 0.2126 * bgProbe.r + 0.7152 * bgProbe.g + 0.0722 * bgProbe.b
            root.isDarkTheme = (luminance < 0.5)
        }

        var base = toColor(dict["background"] || dict["bg"], root.isDarkTheme ? "#111111" : "#f5f5f5")
        var fg = toColor(dict["foreground"] || dict["fg"], root.isDarkTheme ? "#e5e5e5" : "#1a1a1a")
        var acc = toColor(dict["accent"] || dict["color4"] || dict["color6"], "#b8b8b8")
        var hasSel = Boolean(dict["selection"] || dict["selection_background"])
        var sel = toColor(dict["selection"] || dict["selection_background"], root.isDarkTheme ? "#222222" : "#e6e6e6")
        var hasMut = Boolean(dict["muted"] || dict["color8"])
        var mut = toColor(dict["muted"] || dict["color8"], root.isDarkTheme ? "#888888" : "#666666")

        root.bgBase = base

        if (root.isDarkTheme) {
            root.bgDark = dict["dark_background"] ? toColor(dict["dark_background"], "#0a0a0a") : Qt.darker(base, 1.25)
            root.bgSurface = dict["lighter_background"]
                ? toColor(dict["lighter_background"], "#1a1a1a")
                : (hasSel ? sel : Qt.lighter(base, 1.3))
            root.bgCard = (hasSel && sel !== base) ? sel : Qt.lighter(base, 1.5)
            root.bgCardHover = Qt.lighter(root.bgCard, 1.15)
            root.border = hasMut ? mut : Qt.rgba(fg.r, fg.g, fg.b, 0.2)
            root.borderLight = Qt.rgba(acc.r, acc.g, acc.b, 0.35)
            root.textMain = dict["bright_foreground"] ? toColor(dict["bright_foreground"], fg) : fg
            root.textMuted = dict["light_foreground"]
                ? toColor(dict["light_foreground"], mut)
                : (hasMut ? mut : Qt.rgba(fg.r, fg.g, fg.b, 0.65))
            root.textDim = dict["dark_foreground"]
                ? toColor(dict["dark_foreground"], mut)
                : (dict["color8"] ? toColor(dict["color8"], mut) : Qt.rgba(fg.r, fg.g, fg.b, 0.4))
        } else {
            root.bgDark = dict["dark_background"] ? toColor(dict["dark_background"], "#e5e5e5") : Qt.darker(base, 1.08)
            root.bgSurface = dict["lighter_background"] ? toColor(dict["lighter_background"], "#ffffff") : Qt.lighter(base, 1.02)
            root.bgCard = (hasSel && sel !== base) ? sel : Qt.darker(base, 1.04)
            root.bgCardHover = Qt.darker(root.bgCard, 1.06)
            root.border = hasMut ? mut : Qt.rgba(fg.r, fg.g, fg.b, 0.2)
            root.borderLight = Qt.rgba(acc.r, acc.g, acc.b, 0.35)
            root.textMain = dict["bright_foreground"] ? toColor(dict["bright_foreground"], fg) : fg
            root.textMuted = dict["light_foreground"]
                ? toColor(dict["light_foreground"], mut)
                : (hasMut ? mut : Qt.rgba(fg.r, fg.g, fg.b, 0.65))
            root.textDim = dict["dark_foreground"]
                ? toColor(dict["dark_foreground"], mut)
                : Qt.rgba(fg.r, fg.g, fg.b, 0.4)
        }

        root.accent = acc
        root.accentHover = root.isDarkTheme ? Qt.lighter(acc, 1.15) : Qt.darker(acc, 1.12)
        root.accentSuccess = toColor(dict["bright_green"] || dict["green"], "#a6da95")
        root.accentWarning = toColor(dict["yellow"] || dict["bright_yellow"], "#eed49f")
        root.accentDanger = toColor(dict["red"] || dict["bright_red"], "#ed8796")
    }

    property FileView colorsFile: FileView {
        id: colorsFile
        path: root.omarchyStateDir !== "" ? (root.omarchyStateDir + "/theme/colors.toml") : ""
        watchChanges: true
        printErrors: false
        onLoaded: root.loadColors(text())
        onFileChanged: reload()
    }

    property FileView themeNameFile: FileView {
        id: themeNameFile
        path: root.omarchyStateDir !== "" ? (root.omarchyStateDir + "/theme.name") : ""
        watchChanges: true
        printErrors: false
        onLoaded: {
            var n = String(text() || "").trim()
            if (n.length > 0 && n !== root.themeName) {
                root.themeName = n
                root.lastLoadedRaw = ""
                colorsFile.reload()
            }
        }
        onFileChanged: {
            reload()
            root.lastLoadedRaw = ""
            colorsFile.reload()
        }
    }
}
