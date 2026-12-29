import QtQuick

// Line graph with faint grid; one shared y-axis from zero. series: [{values: [], color: "#hex"}]
// (series values must all be the same length when stacked). Hovering shows the values of the point
// under the mouse, each beside its line (with the series' `name`, if it has one); they stay on that
// point as the graph moves on, until the mouse moves.
Canvas {
    id: root
    // painted on its own thread: repainting every graph when the stats panel opens would otherwise
    // hold up the panel's opening animation
    renderStrategy: Canvas.Threaded
    // only drawn while the panel is open: drawing asked for before (the theme's colors fading in at
    // startup) piles up, and held the graphs up for seconds once it was opened
    property bool live: true
    onLiveChanged: if (live) requestPaint()
    property var series: []
    property real ymax: 100
    property int points: 120
    property int newest: 0          // the newest point's number (they are counted up as they are made)
    property real interval: 1       // seconds between samples (for the time-ago labels)
    readonly property int labelH: 16  // strip under the plot for the time-ago labels
    property color gridColor: "#26000000"
    property color labelColor: "#80101820"
    property string maxLabel: ""
    // mirrored (network): series[0] grows up from the center line on its own scale (ymax),
    // series[1] grows down on its scale (ymax2); each scale is labeled at its outer edge.
    property bool mirrored: false
    property real ymax2: 100
    property string maxLabel2: ""
    // stacked (RAM): each series is drawn on top of the ones before it, filled down to them
    property bool stacked: false
    property bool dots: false              // mark each point with a dot, to aim at when hovering
    property var format: v => v + "%"      // a value as text, for the hover labels
    property color tipColor: "#10141a"
    property color tipTextColor: "#c3cadb"

    onSeriesChanged: requestPaint()
    onYmaxChanged: requestPaint()
    onYmax2Changed: requestPaint()
    onIntervalChanged: requestPaint()
    onPointsChanged: requestPaint()
    onMirroredChanged: requestPaint()
    onStackedChanged: requestPaint()
    onDotsChanged: requestPaint()
    onGridColorChanged: requestPaint()
    onLabelColorChanged: requestPaint()

    onPaint: {
        if (!live) return
        const ctx = getContext("2d")
        ctx.reset()
        const w = width, h = height - labelH
        const step = w / (points - 1)
        const quarter = Math.max(Math.floor(points / 4), 1)   // guides at 1/4, 2/4, 3/4 of the window
        const mid = Math.round(h / 2) + 0.5
        ctx.strokeStyle = gridColor
        ctx.lineWidth = 1
        const lines = mirrored ? [0.5, mid, h - 0.5] : [0.5, Math.round(h / 2) + 0.5, h - 0.5]
        for (const y of lines) {
            ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(w, y); ctx.stroke()
        }
        const ago = sec => {
            sec = Math.round(sec)
            const h = Math.floor(sec / 3600), m = Math.floor(sec % 3600 / 60), r = sec % 60
            if (h) return "-" + h + "h" + (m ? " " + (m < 10 ? "0" : "") + m + "m" : "")
            return m ? "-" + m + "m" + (r ? " " + (r < 10 ? "0" : "") + r + "s" : "") : "-" + r + "s"
        }
        ctx.font = "12px sans-serif"
        ctx.textAlign = "center"
        for (let k = quarter; k < points; k += quarter) {
            const x = Math.round(w - k * step) + 0.5
            ctx.strokeStyle = gridColor
            ctx.beginPath(); ctx.moveTo(x, 0); ctx.lineTo(x, h); ctx.stroke()
            ctx.fillStyle = labelColor
            ctx.fillText(ago(k * interval), x, h + 13)
        }
        ctx.textAlign = "left"
        const rgba = (c, a) => Qt.rgba(Qt.color(c).r, Qt.color(c).g, Qt.color(c).b, a)
        // as large as their spacing allows; squares when tiny (they look the same and draw faster)
        const dotR = Math.max(1.5, Math.min(3.5, step * 0.3))
        const drawDots = (n, x, y) => {
            ctx.fillStyle = tipColor
            for (let i = 0; i < n; i++) {
                if (dotR < 2) { ctx.fillRect(x(i) - dotR, y(i) - dotR, 2 * dotR, 2 * dotR); continue }
                ctx.beginPath(); ctx.arc(x(i), y(i), dotR, 0, 2 * Math.PI); ctx.fill()
            }
        }
        if (stacked) {
            const px = (i, n) => w - (n - 1 - i) * step
            const py = val => h - 1 - (h - 2) * Math.min(val / ymax, 1)
            let below = null   // running totals of the series drawn so far
            for (const s of series) {
                const v = s.values
                if (!v || v.length < 2) continue
                const n = v.length
                const top = v.map((x, i) => x + (below ? below[i] : 0))
                ctx.beginPath()
                ctx.moveTo(px(0, n), py(top[0]))
                for (let i = 1; i < n; i++) ctx.lineTo(px(i, n), py(top[i]))
                ctx.strokeStyle = s.color
                ctx.lineWidth = 2
                ctx.lineJoin = "round"
                ctx.stroke()
                for (let i = n - 1; i >= 0; i--) ctx.lineTo(px(i, n), py(below ? below[i] : 0))
                ctx.closePath()
                ctx.fillStyle = rgba(s.color, 0.3)
                ctx.fill()
                if (dots) drawDots(n, i => px(i, n), i => py(top[i]))
                below = top
            }
        } else for (let k = 0; k < series.length; k++) {
            const s = series[k]
            const v = s.values
            if (!v || v.length < 2) continue
            const n = v.length
            // base line and direction: plain graphs grow up from the bottom; mirrored ones from the middle
            const base = mirrored ? mid : h - 1
            const dir = mirrored && k === 1 ? 1 : -1
            const span = mirrored ? (h / 2 - 1) : (h - 2)
            const scale = mirrored && k === 1 ? ymax2 : ymax
            const px = i => w - (n - 1 - i) * step
            const py = val => base + dir * span * Math.min(val / scale, 1)
            ctx.beginPath()
            ctx.moveTo(px(0), py(v[0]))
            for (let i = 1; i < n; i++) ctx.lineTo(px(i), py(v[i]))
            ctx.strokeStyle = s.color
            ctx.lineWidth = 2
            ctx.lineJoin = "round"
            ctx.stroke()
            ctx.lineTo(px(n - 1), base); ctx.lineTo(px(0), base); ctx.closePath()
            const far = base + dir * span
            const g = ctx.createLinearGradient(0, far, 0, base)
            g.addColorStop(0, rgba(s.color, 0.35))
            g.addColorStop(1, rgba(s.color, 0.02))
            ctx.fillStyle = g
            ctx.fill()
            if (dots) drawDots(n, px, i => py(v[i]))
        }
        ctx.fillStyle = labelColor
        ctx.font = "12px sans-serif"
        if (maxLabel) ctx.fillText(maxLabel, 4, 14)
        if (mirrored && maxLabel2) ctx.fillText(maxLabel2, 4, h - 6)
    }

    // ---- the values under the mouse, drawn over the graph (which isn't repainted) ----
    HoverHandler { id: hover; onHoveredChanged: tip.pick() }
    Item {
        id: tip
        readonly property real plotH: root.height - root.labelH
        readonly property real step: root.width / (root.points - 1)
        readonly property int count: root.series.length ? root.series[0].values.length : 0
        // the point nearest to the mouse when it last moved, by its number
        property int picked: 0
        readonly property point mouse: hover.point.position
        onMouseChanged: pick()
        function pick() { picked = root.newest - Math.round((root.width - mouse.x) / step) }
        readonly property int ago: root.newest - picked   // counted back from the newest (at the right edge)
        readonly property int at: count - 1 - ago
        readonly property real px: root.width - ago * step
        function valueOf(k) { return root.series[k]?.values[at] ?? 0 }
        function yOf(k) {   // where onPaint draws it
            if (root.mirrored) {
                const mid = Math.round(plotH / 2) + 0.5, span = plotH / 2 - 1
                return k === 1 ? mid + span * Math.min(valueOf(1) / root.ymax2, 1) : mid - span * Math.min(valueOf(0) / root.ymax, 1)
            }
            let v = valueOf(k)
            if (root.stacked) for (let i = 0; i < k; i++) v += valueOf(i)
            return plotH - 1 - (plotH - 2) * Math.min(v / root.ymax, 1)
        }
        visible: hover.hovered && count > 1 && at >= 0 && ago >= 0
        anchors.fill: parent

        Rectangle {
            x: Math.min(Math.round(tip.px), root.width - 1)
            width: 1; height: tip.plotH
            color: root.labelColor
        }
        Repeater {
            model: root.series.length
            delegate: Item {
                id: mark
                required property int index
                readonly property real py: tip.yOf(index)
                // the lower line's label goes below it, so the two don't meet
                readonly property bool below: root.mirrored ? index === 1 : root.stacked && index === 0
                Rectangle {
                    x: tip.px - 4; y: mark.py - 4
                    width: 8; height: 8; radius: 4
                    color: root.series[mark.index]?.color ?? "transparent"
                    border.width: 1; border.color: root.tipTextColor
                }
                Rectangle {
                    x: tip.px + 10 + width > root.width ? tip.px - 10 - width : tip.px + 10
                    y: Math.max(0, Math.min(tip.plotH - height, mark.below ? mark.py + 6 : mark.py - height - 6))
                    width: label.implicitWidth + 14; height: label.implicitHeight + 6
                    radius: 6
                    color: root.tipColor
                    Text {
                        id: label
                        anchors.centerIn: parent
                        text: (root.series[mark.index]?.name ? root.series[mark.index].name + " " : "") + root.format(tip.valueOf(mark.index))
                        color: root.tipTextColor
                        font.family: "CodeNewRoman Nerd Font Mono"; font.pixelSize: 15
                    }
                }
            }
        }
    }
}
