import QtQuick
import Quickshell
import Quickshell.Io

// Top-right corner: the stats numbers (collapsed, where waybar's right section is) that grow into
// the full stats panel in the same corner when clicked.
Item {
    id: corner
    required property var theme
    property bool open: false
    signal toggle()

    // Geometry shared with Frame.qml: the numbers live in the top band; the panel hangs from the
    // band at the right and its piece of the frame is drawn on the stats corner's surface (shell.qml).
    readonly property int band: 48
    readonly property int side: 10         // the frame's side bands (Frame.qml)
    readonly property int collapsedW: 900
    readonly property int collapsedH: 39   // height of the numbers row
    readonly property var st: stateFile.value
    readonly property int points: st.points || 600
    readonly property real interval: st.interval || 1
    readonly property string mode: st.mode || "average"   // how a point is made from 1s samples: "average", "sample" or "max"

    // Graph settings live in hypr/sysstats.json; sysstatsd.py samples once a second regardless and
    // applies a change at once, redrawing the graphs from the samples it kept.
    FileView {
        id: settings
        path: Quickshell.env("HOME") + "/.config/hypr/sysstats.json"
        atomicWrites: true
        printErrors: true
    }
    function setSampling(interval, points, mode) {
        settings.setText(JSON.stringify({ interval: interval, points: points, mode: mode || corner.mode }, null, 2) + "\n")
    }
    function span(seconds) {
        const h = Math.floor(seconds / 3600), m = Math.floor(seconds % 3600 / 60), s = Math.round(seconds % 60)
        const pad = n => (n < 10 ? "0" : "") + n
        return "last " + (h ? h + "h " + pad(m) + "m" : m ? m + "m " + pad(s) + "s" : s + "s")
    }

    // The button below the cards expands the open panel to nearly the whole screen, for as many pixels
    // across as there are points. It is a toggle, kept for the next time the panel opens. The cards are
    // laid out again (`wide`) once they have faded out, so the graphs don't resize while the panel grows.
    property bool expanded: false
    property bool wide: false
    onExpandedChanged: relayout.restart()
    Timer { id: relayout; interval: 120; onTriggered: corner.wide = corner.expanded }
    function setExpanded(on) {
        expanded = on
        savedExpanded.setText(on ? "on" : "off")
    }
    FileView {
        id: savedExpanded
        path: Quickshell.env("HOME") + "/.cache/quickshell-stats-expanded"
        printErrors: false
        onLoaded: corner.expanded = text().trim() === "on"
    }
    // a dot on every point of the graphs, also kept
    property bool dots: false
    function setDots(on) {
        dots = on
        savedDots.setText(on ? "on" : "off")
    }
    FileView {
        id: savedDots
        path: Quickshell.env("HOME") + "/.cache/quickshell-stats-dots"
        printErrors: false
        onLoaded: corner.dots = text().trim() === "on"
    }
    // its region of the frame covers the screen until the panel is back to its usual size (Frame.qml)
    readonly property bool full: (open && wide) || panelW > openW || panelH > openH

    // size of the panel below the band: fit the cards, same 16px space at top and bottom
    readonly property real openW: 1000
    readonly property int controlsH: 34    // the sampling controls row above the cards
    readonly property int footerH: 28      // the row of buttons below them
    property real maxH: 1800               // the most the panel may grow below the band (shell.qml: its corner's size)
    property real wideW: 1000              // the expanded panel's size (shell.qml: the screen's)
    property real wideMaxH: 1800
    readonly property real openH: fixedH + graphShares * openBlockH
    readonly property real wideH: fixedH + graphShares * blockFor(wideMaxH)
    // Every graph fits without scrolling: the graphs share the height left after the fixed parts
    // (the rows, the cards' padding, gaps), up to their full 164px (more when expanded); the network
    // graph gets two shares
    readonly property int gpuCount: Object.keys(st.gpus || {}).length
    readonly property int cardCount: 3 + gpuCount
    readonly property int graphShares: 4 + 2 * gpuCount   // CPU 1, RAM 1, network 2, each GPU 2
    readonly property int innerGaps: gpuCount   // the 10px gaps between graphs inside a card (each GPU: 1)
    readonly property int fixedH: controlsH + 12 + 12 + footerH + 32 + cardCount * 28 + (cardCount - 1) * 16 + innerGaps * 10
    function blockFor(h) { return Math.floor((h - fixedH) / graphShares) }
    readonly property real openBlockH: Math.min(164, blockFor(maxH))
    readonly property real blockH: wide ? blockFor(wideMaxH) : openBlockH
    property real panelW: collapsedW
    property real panelH: 0
    anchors { top: parent.top; right: parent.right; rightMargin: side }
    width: panelW
    height: band + panelH

    // Opening decelerates as it nears full size; closing starts slow and speeds up. No overshoot.
    // (States + transitions rather than a Behavior: the easing is picked by direction, whereas a
    // Behavior read `open` before it had updated and used the wrong curve.)
    states: [
        State {
            name: "open"
            when: corner.open && !corner.wide
            PropertyChanges { target: corner; panelW: corner.openW; panelH: corner.openH }
        },
        State {
            name: "wide"
            when: corner.open && corner.wide
            PropertyChanges { target: corner; panelW: corner.wideW; panelH: corner.wideH }
        }
    ]
    transitions: [
        Transition {   // opening, and between the two sizes
            to: "open,wide"
            NumberAnimation { property: "panelW"; duration: 520; easing.type: Easing.OutQuint }
            NumberAnimation { property: "panelH"; duration: 620; easing.type: Easing.OutQuint }
        },
        Transition {
            to: ""
            NumberAnimation { property: "panelW"; duration: 430; easing.type: Easing.InQuint }
            NumberAnimation { property: "panelH"; duration: 500; easing.type: Easing.InQuint }
        }
    ]

    function fmtBytes(n) {
        const units = ["B", "KiB", "MiB", "GiB", "TiB"]
        let i = 0
        while (n >= 1024 && i < units.length - 1) { n /= 1024; i++ }
        return (i === 0 ? n.toFixed(0) : n.toFixed(1)) + " " + units[i]
    }
    function niceCeiling(v) {
        if (v <= 0) return 1
        const mag = Math.pow(10, Math.floor(Math.log10(v)))
        for (const m of [1, 2, 5, 10]) if (v <= m * mag) return m * mag
        return v
    }
    function last(a) { return a && a.length ? a[a.length - 1] : 0 }

    readonly property string rundir: Quickshell.env("XDG_RUNTIME_DIR") + "/sysstats/"
    // the full history only matters while the panel is open: read when it opens and then whenever the
    // sampler writes it (once per sampling interval); once at startup, so the panel's size is known
    // before it first opens
    JsonFile { id: stateFile; path: corner.rundir + "state.json"; active: false; watch: corner.open }
    Component.onCompleted: stateFile.load()
    onOpenChanged: if (open) stateFile.load()

    // click anywhere on it to morph between the numbers and the panel (Escape and a click
    // outside also close it, see shell.qml). Declared before the panel so the buttons inside
    // it (above) take their own clicks.
    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: corner.toggle()
    }

    // (the numbers themselves are StatsNumbers.qml, on the bar surface above this one)

    // ---- expanded: the panel ----
    Item {
        id: panel
        anchors { fill: parent; margins: 16; topMargin: corner.band + 16 }
        clip: true
        opacity: corner.open && corner.wide === corner.expanded ? 1 : 0
        visible: opacity > 0
        Behavior on opacity {   // content fades in once the shape has (nearly) finished growing
            id: fade
            SequentialAnimation {
                PauseAnimation { duration: fade.targetValue ? 300 : 0 }
                NumberAnimation { duration: fade.targetValue ? 150 : 100 }
            }
        }

        // ---- the sampling controls, under the numbers ----
        Item {
            id: controlsBar
            anchors { top: parent.top; left: parent.left; right: parent.right }
            height: corner.controlsH

            Row {
                id: controls
            anchors.verticalCenter: parent.verticalCenter
                    spacing: 6
                Text {
                    text: "every"
                    color: corner.theme.ink
                    font.family: "CodeNewRoman Nerd Font Mono"; font.pixelSize: 15
                    anchors.verticalCenter: parent.verticalCenter
                    rightPadding: 6
                }
                Repeater {
                    model: [1, 2, 3, 5, 10]
                    delegate: Chip {
                        required property int modelData
                        theme: corner.theme
                        anchors.verticalCenter: parent.verticalCenter
                        label: modelData + "s"
                        selected: corner.interval === modelData
                        onClicked: corner.setSampling(modelData, corner.points)
                    }
                }
                Item { width: 18; height: 1 }
                Text {
                    text: "points"
                    color: corner.theme.ink
                    font.family: "CodeNewRoman Nerd Font Mono"; font.pixelSize: 15
                    anchors.verticalCenter: parent.verticalCenter
                    rightPadding: 6
                }
                // a slider over fixed stops; the setting is written when it is let go
                Item {
                    id: pointsSlider
                    readonly property var stops: [300, 600, 1200, 1800, 2700, 3600]
                    readonly property int last: stops.length - 1
                    // the stop being dragged to (kept until the sampler has applied it), else the setting's
                    property int dragged: -1
                    readonly property int current: dragged >= 0 ? dragged : nearest(corner.points)
                    function nearest(p) {
                        let best = 0
                        for (let i = 1; i < stops.length; i++)
                            if (Math.abs(stops[i] - p) < Math.abs(stops[best] - p)) best = i
                        return best
                    }
                    function stopAt(x) { return Math.max(0, Math.min(last, Math.round((x - 8) / (width - 16) * last))) }
                    function xOf(i) { return 8 + (width - 16) * i / last }
                    width: 150; height: 28
                    anchors.verticalCenter: parent.verticalCenter
                    Connections { target: corner; function onPointsChanged() { pointsSlider.dragged = -1 } }

                    Rectangle {   // the track, filled up to the knob
                        x: 8; width: parent.width - 16; height: 4; radius: 2
                        anchors.verticalCenter: parent.verticalCenter
                        color: Qt.rgba(corner.theme.ink.r, corner.theme.ink.g, corner.theme.ink.b, 0.25)
                        Rectangle {
                            width: parent.width * pointsSlider.current / pointsSlider.last
                            height: parent.height; radius: 2
                            color: corner.theme.ink
                        }
                    }
                    Repeater {   // a dot at each stop
                        model: pointsSlider.stops.length
                        delegate: Rectangle {
                            required property int index
                            x: pointsSlider.xOf(index) - 3
                            anchors.verticalCenter: parent.verticalCenter
                            width: 6; height: 6; radius: 3
                            color: corner.theme.ink
                        }
                    }
                    Rectangle {   // the knob
                        x: pointsSlider.xOf(pointsSlider.current) - 7
                        anchors.verticalCenter: parent.verticalCenter
                        width: 14; height: 14; radius: 7
                        color: pointsArea.containsMouse || pointsArea.pressed ? corner.theme.hover : corner.theme.ink
                    }
                    MouseArea {
                        id: pointsArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onPressed: event => pointsSlider.dragged = pointsSlider.stopAt(event.x)
                        onPositionChanged: event => { if (pressed) pointsSlider.dragged = pointsSlider.stopAt(event.x) }
                        onReleased: {
                            const p = pointsSlider.stops[pointsSlider.dragged]
                            if (p === corner.points) pointsSlider.dragged = -1
                            else corner.setSampling(corner.interval, p)
                        }
                    }
                }
                Text {
                    text: pointsSlider.dragged >= 0 ? pointsSlider.stops[pointsSlider.dragged] : corner.points
                    color: corner.theme.ink
                    font.family: "CodeNewRoman Nerd Font Mono"; font.pixelSize: 15
                    anchors.verticalCenter: parent.verticalCenter
                }
                Item { width: 12; height: 1 }
                // a point per interval: the average of its 1s samples, just the last of them, or the highest
                Repeater {
                    model: ["average", "sample", "max"]
                    delegate: Chip {
                        required property string modelData
                        theme: corner.theme
                        anchors.verticalCenter: parent.verticalCenter
                        label: modelData
                        selected: corner.mode === modelData
                        onClicked: corner.setSampling(corner.interval, corner.points, modelData)
                    }
                }
            }
            Text {
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                text: corner.span(corner.interval * corner.points)
                color: corner.theme.ink
                font.family: "CodeNewRoman Nerd Font Mono"; font.pixelSize: 16
            }
        }

        Flickable {
            anchors { top: controlsBar.bottom; topMargin: 12; left: parent.left; right: parent.right; bottom: footer.top; bottomMargin: 12 }
            interactive: contentHeight > height   // only scrolls if the cards outgrow the screen
            contentHeight: cards.implicitHeight
            clip: true
            Column {
                id: cards
                width: (corner.wide ? corner.wideW : corner.openW) - 32   // fixed, so the graphs don't resize while the panel grows
                spacing: 16

                Card {
                    theme: corner.theme; width: parent.width
                    GraphBlock {
                        theme: corner.theme; width: parent.width; implicitHeight: corner.blockH; points: corner.points; interval: corner.interval; newest: corner.st.newest || 0; dots: corner.dots; live: corner.open
                        title: "CPU"
                        value: corner.last(corner.st.cpu).toFixed(0) + "%   " + ((corner.st.freq || 0) / 1000).toFixed(1) + " GHz"
                        ymax: 100; maxLabel: "100%"
                        series: [{ values: corner.st.cpu || [], color: corner.theme.series[3] }]
                    }
                }
                Card {
                    theme: corner.theme; width: parent.width
                    // used, with cached stacked on it; scaled to their peak (most of the RAM is
                    // usually free, so a scale up to the total would squash both to the bottom)
                    GraphBlock {
                        readonly property var used: corner.st.mem_used || []
                        readonly property var cached: corner.st.mem_cached || []
                        readonly property string usedColor: String(corner.theme.series[1])
                        readonly property string cachedColor: String(corner.theme.series[2])
                        theme: corner.theme; width: parent.width; implicitHeight: corner.blockH; points: corner.points; interval: corner.interval; newest: corner.st.newest || 0; dots: corner.dots; live: corner.open
                        title: "RAM"
                        value: "<font color='" + usedColor + "'>■</font> used " + corner.fmtBytes(corner.last(used))
                               + "   <font color='" + cachedColor + "'>■</font> cached " + corner.fmtBytes(corner.last(cached))
                               + "   free " + corner.fmtBytes(corner.last(corner.st.mem_free))
                        stacked: true
                        readonly property real gib: 1073741824
                        ymax: Math.min(corner.st.mem_total || 1,
                                       gib * corner.niceCeiling(Math.max(1, ...used.map((u, i) => (u + (cached[i] || 0)) / gib)) * 1.1))
                        maxLabel: corner.fmtBytes(ymax)
                        format: corner.fmtBytes
                        series: [{ values: used, color: usedColor, name: "used" },
                                 { values: cached, color: cachedColor, name: "cached" }]
                    }
                }
                Card {
                    theme: corner.theme; width: parent.width
                    GraphBlock {
                        theme: corner.theme; width: parent.width; implicitHeight: 2 * corner.blockH; points: corner.points; interval: corner.interval; newest: corner.st.newest || 0; dots: corner.dots; live: corner.open
                        mirrored: true
                        title: "Network"
                        value: "down " + corner.fmtBytes(corner.last(corner.st.net_down)) + "/s   up "
                               + corner.fmtBytes(corner.last(corner.st.net_up)) + "/s"
                        // each direction has its own scale (floor 100 KiB/s), labeled at its edge
                        ymax: corner.niceCeiling(Math.max(102400, ...(corner.st.net_down || [])) * 1.1)
                        ymax2: corner.niceCeiling(Math.max(102400, ...(corner.st.net_up || [])) * 1.1)
                        maxLabel: corner.fmtBytes(ymax) + "/s"
                        maxLabel2: corner.fmtBytes(ymax2) + "/s"
                        format: v => corner.fmtBytes(v) + "/s"
                        series: [{ values: corner.st.net_down || [], color: corner.theme.series[3], name: "down" },
                                 { values: corner.st.net_up || [], color: corner.theme.series[4], name: "up" }]
                    }
                }
                Repeater {
                    model: Object.keys(corner.st.gpus || {}).sort()
                    delegate: Card {
                        required property string modelData
                        readonly property var g: corner.st.gpus[modelData]
                        theme: corner.theme; width: parent.width
                        GraphBlock {
                            theme: corner.theme; width: parent.width; implicitHeight: corner.blockH; points: corner.points; interval: corner.interval; newest: corner.st.newest || 0; dots: corner.dots; live: corner.open
                            title: g.name + " usage"
                            value: corner.last(g.util).toFixed(0) + "%"
                            ymax: 100; maxLabel: "100%"
                            series: [{ values: g.util || [], color: corner.theme.series[5] }]
                        }
                        GraphBlock {
                            theme: corner.theme; width: parent.width; implicitHeight: corner.blockH; points: corner.points; interval: corner.interval; newest: corner.st.newest || 0; dots: corner.dots; live: corner.open
                            title: g.name + " memory"
                            value: corner.fmtBytes(corner.last(g.mem)) + " / " + corner.fmtBytes(g.mem_total)
                            ymax: g.mem_total || 1; maxLabel: corner.fmtBytes(g.mem_total || 0)
                            format: corner.fmtBytes
                            series: [{ values: g.mem || [], color: corner.theme.series[1] }]
                        }
                    }
                }
            }
        }

        // ---- the dots and expand buttons, below the cards ----
        Item {
            id: footer
            anchors { bottom: parent.bottom; left: parent.left; right: parent.right }
            height: corner.footerH
            Row {
                anchors.right: parent.right
                spacing: 6
                Chip {
                    theme: corner.theme
                    label: "• dots"
                    selected: corner.dots
                    onClicked: corner.setDots(!corner.dots)
                }
                Chip {
                    theme: corner.theme
                    label: String.fromCodePoint(0xF0293) + " expand"
                    selected: corner.expanded
                    onClicked: corner.setExpanded(!corner.expanded)
                }
            }
        }
    }
}
