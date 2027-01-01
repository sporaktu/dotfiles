// System Resources: compact panel readouts; hover a readout for its top consumers,
// click for the full breakdown. Per-process data comes from KSysGuard's own models
// and is only collected while a tooltip or the popup is open.
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.plasma5support as P5Support
import org.kde.kirigami as Kirigami
import org.kde.ksysguard.sensors as Sensors
import org.kde.ksysguard.process as Process

PlasmoidItem {
    id: root

    // ---- settings -------------------------------------------------------
    readonly property string gpu: "gpu/gpu0"                 // RTX 5090
    readonly property var keyboardHalves: [
        { mac: "F9:DE:21:CE:90:C6", label: "L" },   // owner's best guess 2026-12-19: the half they plugged in rose
        { mac: "E9:52:1D:90:93:D2", label: "R" }
    ]
    readonly property string mouseCommand: "sh -c '\"$HOME/.local/bin/sysmon-mouse-battery\"'"
    readonly property string keyboardCommand: "sh -c '\"$HOME/.local/bin/sysmon-keyboard-battery\" " + keyboardHalves.map(h => h.mac).join(" ") + "'"
    readonly property string modelCommand: "sh -c '\"$HOME/.local/bin/sysmon-local-model\"'"
    readonly property string diskCommand: "sh -c '\"$HOME/.local/bin/sysmon-disks\"'"
    readonly property int topN: 6

    preferredRepresentation: compactRepresentation
    toolTipMainText: ""
    toolTipSubText: ""
    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground

    // ---- formatting -----------------------------------------------------
    function num(v) { return (typeof v === "number" && isFinite(v)) ? v : 0 }
    function bytes(b) {
        b = num(b)
        var u = ["B", "K", "M", "G", "T"], i = 0
        while (b >= 1024 && i < u.length - 1) { b /= 1024; i++ }
        return (i === 0 ? Math.round(b) : (b >= 100 ? b.toFixed(0) : b.toFixed(1))) + u[i]
    }
    function rate(b) { return bytes(b) + "/s" }
    function pct(v) { return Math.round(num(v)) + "%" }
    function levelColor(v, warn, bad) {
        v = num(v)
        return v >= bad ? Kirigami.Theme.negativeTextColor : v >= warn ? Kirigami.Theme.neutralTextColor : Kirigami.Theme.textColor
    }
    function batteryColor(v) {
        if (v === undefined || v === null) return Kirigami.Theme.disabledTextColor
        return v <= 15 ? Kirigami.Theme.negativeTextColor : v <= 30 ? Kirigami.Theme.neutralTextColor : Kirigami.Theme.textColor
    }
    function batteryText(v) { return (v === undefined || v === null) ? "–" : Math.round(v) + "%" }

    // ---- always-on sensors (cheap: one D-Bus subscription each) ---------
    component S: Sensors.Sensor { updateRateLimit: 2000 }
    S { id: cpuUse; sensorId: "cpu/all/usage" }
    S { id: cpuTemp; sensorId: "cpu/all/averageTemperature" }
    S { id: cpuFreq; sensorId: "cpu/all/averageFrequency" }
    S { id: memUsed; sensorId: "memory/physical/used" }
    S { id: memTotal; sensorId: "memory/physical/total" }
    S { id: memCache; sensorId: "memory/physical/cache" }
    S { id: swapUsed; sensorId: "memory/swap/used" }
    S { id: swapTotal; sensorId: "memory/swap/total" }
    S { id: gpuUse; sensorId: root.gpu + "/usage" }
    S { id: gpuName; sensorId: root.gpu + "/name" }
    S { id: gpuTemp; sensorId: root.gpu + "/temperature" }
    S { id: gpuPower; sensorId: root.gpu + "/power" }
    S { id: vramUsed; sensorId: root.gpu + "/usedVram" }
    S { id: vramTotal; sensorId: root.gpu + "/totalVram" }
    S { id: netDown; sensorId: "network/all/download" }
    S { id: netUp; sensorId: "network/all/upload" }
    S { id: diskRead; sensorId: "disk/all/read" }
    S { id: diskWrite; sensorId: "disk/all/write" }

    readonly property real memPct: num(memTotal.value) > 0 ? 100 * num(memUsed.value) / num(memTotal.value) : 0
    readonly property real vramPct: num(vramTotal.value) > 0 ? 100 * num(vramUsed.value) / num(vramTotal.value) : 0
    // Helper reads each half over Bluetooth (which stays up while a cable is in) and checks
    // whether it is on this computer's USB. A wall charger can't be seen, so a level that
    // went up within the last 30 minutes also counts as charging.
    property var kb: []
    Timer { interval: 20000; running: true; repeat: true; triggeredOnStart: true; onTriggered: exec.connectSource(root.keyboardCommand) }
    property var kbPrev: [undefined, undefined]
    property var kbRoseAt: [0, 0]
    property double now: Date.now()
    Timer { interval: 60000; running: true; repeat: true; onTriggered: root.now = Date.now() }
    readonly property double startedAt: Date.now()
    function kbSeen(i, v) {
        if (v === undefined || v <= 0) return
        if (Date.now() - startedAt < 30000) {          // first readings settle; not a rise
            var first = kbPrev.slice(); first[i] = v; kbPrev = first
            return
        }
        var prev = kbPrev[i], rose = kbRoseAt.slice()
        if (prev !== undefined && v > prev) rose[i] = Date.now()
        else if (prev !== undefined && v < prev) rose[i] = 0
        var p = kbPrev.slice(); p[i] = v
        kbPrev = p; kbRoseAt = rose; now = Date.now()
    }
    function kbUsb(i) { return !!(kb[i] && kb[i].usb) }
    function kbCharging(i) { return kbUsb(i) || (kbRoseAt[i] > 0 && now - kbRoseAt[i] < 30 * 60000) }
    function kbLevel(i) {
        var h = kb[i]
        if (!h) return undefined
        if (typeof h.level === "number") return h.level
        return (h.usb && h.last) ? h.last.level : undefined      // on the cable, Bluetooth down: last reading
    }
    function kbState(i) {
        var h = kb[i]
        if (!h) return " (not read yet)"
        var live = typeof h.level === "number"
        var t = h.usb ? ", plugged in" : kbCharging(i) ? ", charging (level rising)" : ""
        if (!live && h.usb && h.last) t += ", level from " + Qt.formatDateTime(new Date(h.last.at * 1000), "ddd HH:mm")
        if (!h.connected) t += h.usb ? " (Bluetooth not connected)" : " (not connected)"
        return t
    }

    // ---- mouse battery (helper asks the mouse once a minute; it only answers while awake) ----
    property var mouse: ({ ok: false, why: "not read yet" })
    property var mouseGood: null         // last good reading
    property double mouseGoodAt: 0
    P5Support.DataSource {
        id: exec
        engine: "executable"
        onNewData: (source, data) => {
            disconnectSource(source)
            if (source === root.modelCommand) {
                try { root.localModels = JSON.parse(data.stdout).models || [] } catch (e) { root.localModels = [] }
                return
            }
            if (source === root.keyboardCommand) {
                try {
                    root.kb = JSON.parse(data.stdout).halves || []
                    root.kb.forEach((h, i) => { if (typeof h.level === "number") root.kbSeen(i, h.level) })
                } catch (e) { root.kb = [] }
                return
            }
            if (source === root.diskCommand) {
                try { root.disks = JSON.parse(data.stdout).disks || [] } catch (e) { root.disks = [] }
                return
            }
            try {
                root.mouse = JSON.parse(data.stdout)
                if (root.mouse.ok) { root.mouseGood = root.mouse; root.mouseGoodAt = Date.now() }
                else if (root.mouse.last) { root.mouseGood = root.mouse.last; root.mouseGoodAt = root.mouse.last.at * 1000 }
            } catch (e) { root.mouse = { ok: false, why: "helper failed" } }
        }
    }
    Timer { interval: 60000; running: true; repeat: true; triggeredOnStart: true; onTriggered: exec.connectSource(root.mouseCommand) }
    // ---- mounted disks; drives plugged in later show up by themselves ----
    property var disks: []
    readonly property var panelDisks: disks.filter(d => d.name !== "boot")      // boot is in the details only
    Timer { interval: 15000; running: true; repeat: true; triggeredOnStart: true; onTriggered: exec.connectSource(root.diskCommand) }

    // ---- local model on the GPU (helper asks the known local ports) ------
    property var localModels: []
    Timer { interval: 15000; running: true; repeat: true; triggeredOnStart: true; onTriggered: exec.connectSource(root.modelCommand) }
    readonly property string modelDetail: localModels.length === 0
        ? "No local model server is answering\n(checked ports 8181, 8282, 8080, 11434, 1234)"
        : localModels.map(m => m.name + "\n" + m.id + "  ·  port " + m.port +
            (m.vram > 0 ? "  ·  " + bytes(m.vram) + " VRAM" : "") + "  ·  pid " + m.pid).join("\n\n")
    readonly property var mouseLevel: mouseGood ? mouseGood.level : undefined
    function mouseAge() {
        if (!mouseGood) return ""
        var m = Math.round((Date.now() - mouseGoodAt) / 60000)
        return m < 3 ? "just now" : m < 90 ? m + " min ago" : Math.round(m / 60) + " h ago"
    }

    // ---- per-process data, only while something is looking --------------
    property int hovered: 0
    readonly property bool live: root.expanded || hovered > 0 || hold.running
    Timer { id: hold; interval: 20000 }
    function look(on) { hovered = Math.max(0, hovered + (on ? 1 : -1)); hold.restart() }

    readonly property var attrs: ["usage", "memory", "gpu_memory", "gpu_usage", "netInbound", "netOutbound"]
    property var tops: ({ ready: false })

    Loader {
        id: models
        active: root.live
        sourceComponent: Item {
            property alias procs: pm
            property alias apps: am
            Process.ProcessDataModel { id: pm; enabledAttributes: ["name"].concat(root.attrs) }
            Process.ApplicationDataModel { id: am; enabledAttributes: ["appName"].concat(root.attrs) }
        }
        onActiveChanged: if (!active) root.tops = { ready: false }
    }
    Timer {
        interval: 2000; repeat: true; running: root.live && models.status === Loader.Ready
        triggeredOnStart: false
        onTriggered: root.tops = root.snapshot()
    }

    function collect(model) {
        var agg = {}, rows = model.rowCount(), V = 256   // 256 = raw value role
        for (var r = 0; r < rows; r++) {
            var name = model.data(model.index(r, 0), V)
            if (!name) continue
            name = String(name)
            if (name.indexOf("/") >= 0) name = name.substring(name.lastIndexOf("/") + 1)
            var a = agg[name]
            if (!a) a = agg[name] = { name: name, n: 0, cpu: 0, mem: 0, vram: 0, gpu: 0, down: 0, up: 0, net: 0 }
            a.n++
            a.cpu += num(model.data(model.index(r, 1), V))
            a.mem += num(model.data(model.index(r, 2), V)) * 1024
            a.vram += num(model.data(model.index(r, 3), V)) * 1024
            a.gpu += num(model.data(model.index(r, 4), V))
            a.down += num(model.data(model.index(r, 5), V))
            a.up += num(model.data(model.index(r, 6), V))
        }
        var list = []
        for (var k in agg) { agg[k].net = agg[k].down + agg[k].up; list.push(agg[k]) }
        return list
    }
    function best(list, key) {
        return list.filter(x => x[key] > 0).sort((a, b) => b[key] - a[key]).slice(0, topN)
    }
    function snapshot() {
        var p = collect(models.item.procs), a = collect(models.item.apps), out = { ready: true }
        for (var key of ["cpu", "mem", "vram", "net"])
            out[key] = { apps: best(a, key), procs: best(p, key) }
        return out
    }
    function rowValue(key, x) {
        if (key === "cpu") return pct(x.cpu)
        if (key === "mem") return bytes(x.mem)
        if (key === "vram") return bytes(x.vram) + (x.gpu > 0 ? "  " + pct(x.gpu) : "")
        return "↓" + rate(x.down) + " ↑" + rate(x.up)
    }

    // ---- building blocks ------------------------------------------------
    component TopList: ColumnLayout {
        property string title
        property string key
        property var rows: []
        spacing: 0
        visible: rows.length > 0
        PlasmaComponents.Label {
            text: title; font: Kirigami.Theme.smallFont; opacity: 0.65
            Layout.topMargin: Kirigami.Units.smallSpacing
        }
        Repeater {
            model: rows
            RowLayout {
                Layout.fillWidth: true
                spacing: Kirigami.Units.largeSpacing
                PlasmaComponents.Label {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: modelData.name + (modelData.n > 1 ? "  ×" + modelData.n : "")
                }
                PlasmaComponents.Label {
                    text: root.rowValue(key, modelData)
                    font.features: { "tnum": 1 }
                    horizontalAlignment: Text.AlignRight
                }
            }
        }
    }

    component Section: ColumnLayout {
        property string heading
        property string detail
        property string key
        property real fraction: -1
        spacing: 2
        Layout.alignment: Qt.AlignTop
        Layout.preferredWidth: Kirigami.Units.gridUnit * 17
        RowLayout {
            Layout.fillWidth: true
            Kirigami.Heading { level: 4; text: heading; Layout.fillWidth: true }
        }
        PlasmaComponents.Label { text: detail; visible: text.length > 0; wrapMode: Text.WordWrap; Layout.fillWidth: true; opacity: 0.85 }
        Rectangle {
            visible: fraction >= 0
            Layout.fillWidth: true; Layout.topMargin: 2
            height: 4; radius: 2
            color: Qt.alpha(Kirigami.Theme.textColor, 0.15)
            Rectangle {
                width: parent.width * Math.max(0, Math.min(1, fraction)); height: parent.height; radius: 2
                color: fraction >= 0.9 ? Kirigami.Theme.negativeTextColor : fraction >= 0.75 ? Kirigami.Theme.neutralTextColor : Kirigami.Theme.highlightColor
            }
        }
        PlasmaComponents.Label {
            visible: key.length > 0 && !root.tops.ready
            text: "Measuring…"; opacity: 0.6
        }
        TopList { Layout.fillWidth: true; title: "Apps"; key: parent.key; rows: (root.tops.ready && key) ? root.tops[key].apps : [] }
        TopList { Layout.fillWidth: true; title: "Processes (same name added together)"; key: parent.key; rows: (root.tops.ready && key) ? root.tops[key].procs : [] }
    }

    component DiskList: ColumnLayout {
        spacing: Kirigami.Units.smallSpacing
        Layout.alignment: Qt.AlignTop
        Layout.preferredWidth: Kirigami.Units.gridUnit * 17
        Kirigami.Heading { level: 4; text: "Disks" }
        Repeater {
            model: root.disks.length        // a count, so a refresh doesn't rebuild the rows
            ColumnLayout {
                id: diskRow
                required property int index
                readonly property var d: root.disks[index] || ({ name: "", pct: 0, used: 0, free: 0, total: 0, mount: "" })
                Layout.fillWidth: true
                spacing: 2
                RowLayout {
                    Layout.fillWidth: true
                    PlasmaComponents.Label { text: diskRow.d.name; Layout.fillWidth: true; elide: Text.ElideRight }
                    PlasmaComponents.Label { text: diskRow.d.pct + "%"; color: root.levelColor(diskRow.d.pct, 80, 90); font.features: { "tnum": 1 } }
                }
                PlasmaComponents.Label {
                    text: root.bytes(diskRow.d.used) + " used  ·  " + root.bytes(diskRow.d.free) + " free of " + root.bytes(diskRow.d.total)
                    opacity: 0.85; font.features: { "tnum": 1 }
                }
                Rectangle {
                    Layout.fillWidth: true
                    height: 4; radius: 2
                    color: Qt.alpha(Kirigami.Theme.textColor, 0.15)
                    Rectangle {
                        width: parent.width * Math.max(0, Math.min(1, diskRow.d.pct / 100)); height: parent.height; radius: 2
                        color: diskRow.d.pct >= 90 ? Kirigami.Theme.negativeTextColor : diskRow.d.pct >= 80 ? Kirigami.Theme.neutralTextColor : Kirigami.Theme.highlightColor
                    }
                }
            }
        }
    }

    readonly property string cpuDetail: pct(cpuUse.value) + " of all cores" +
        (num(cpuTemp.value) > 0 ? "  ·  " + Math.round(cpuTemp.value) + " °C" : "") +
        (num(cpuFreq.value) > 0 ? "  ·  " + (cpuFreq.value / 1000).toFixed(1) + " GHz" : "") +
        "\nPer app below: 100% = one full core"
    readonly property string memDetail: bytes(memUsed.value) + " used of " + bytes(memTotal.value) +
        "  ·  " + bytes(memCache.value) + " cache" +
        (num(swapTotal.value) > 0 ? "\nSwap " + bytes(swapUsed.value) + " of " + bytes(swapTotal.value) : "")
    readonly property string gpuDetail: (gpuName.value || "GPU") + "\n" + pct(gpuUse.value) + " busy  ·  VRAM " +
        bytes(vramUsed.value) + " of " + bytes(vramTotal.value) +
        (num(gpuTemp.value) > 0 ? "  ·  " + Math.round(gpuTemp.value) + " °C" : "") +
        (num(gpuPower.value) > 0 ? "  ·  " + Math.round(gpuPower.value) + " W" : "")
    readonly property string netDetail: "↓ " + rate(netDown.value) + "   ↑ " + rate(netUp.value) +
        "\nDisk: read " + rate(diskRead.value) + ", write " + rate(diskWrite.value)
    readonly property string kbDetail: keyboardHalves.map((h, i) =>
        "Lictor " + h.label + " (" + h.mac.substring(0, 5) + "): " + batteryText(kbLevel(i)) + kbState(i)).join("\n") +
        "\nWhile charging, the level can read higher than the battery really is."
    readonly property string mouseDetail: {
        var name = (mouse && mouse.name) || (mouseGood && mouseGood.name) || "Mouse"
        if (mouse.ok) return name + ": " + mouse.level + "%" + (mouse.charging ? ", charging" : "") + "  ·  " + (mouse.mv / 1000).toFixed(2) + " V"
        if (mouseGood) return name + ": " + mouseGood.level + "% as of " + mouseAge() + "\nNow: " + mouse.why
        return name + ": " + mouse.why
    }

    // ---- panel ----------------------------------------------------------
    component Chip: PlasmaCore.ToolTipArea {
        id: chip
        property string label
        property string value
        property color valueColor: Kirigami.Theme.textColor
        property real fraction: -1
        property bool wantsProcesses: true
        property real minWidth: 0
        default property alias tip: tipBox.data
        Layout.fillHeight: true
        implicitWidth: Math.max(minWidth, row.implicitWidth) + Kirigami.Units.smallSpacing * 2
        interactive: false
        onContainsMouseChanged: if (wantsProcesses) root.look(containsMouse)
        mainItem: Item {
            implicitWidth: tipBox.implicitWidth + Kirigami.Units.largeSpacing * 2
            implicitHeight: tipBox.implicitHeight + Kirigami.Units.largeSpacing * 2
            ColumnLayout { id: tipBox; x: Kirigami.Units.largeSpacing; y: Kirigami.Units.largeSpacing }
        }
        MouseArea { anchors.fill: parent; onClicked: root.expanded = !root.expanded }
        Row {
            id: row
            anchors.centerIn: parent
            spacing: Kirigami.Units.smallSpacing
            PlasmaComponents.Label {
                text: chip.label; opacity: 0.6; font: Kirigami.Theme.smallFont
                anchors.baseline: val.baseline
            }
            PlasmaComponents.Label {
                id: val
                text: chip.value; color: chip.valueColor
                font.features: { "tnum": 1 }
            }
        }
        Rectangle {
            visible: chip.fraction >= 0
            anchors { left: row.left; right: row.right; top: row.bottom; topMargin: 1 }
            height: 2; radius: 1
            color: Qt.alpha(Kirigami.Theme.textColor, 0.15)
            Rectangle {
                width: parent.width * Math.max(0, Math.min(1, chip.fraction)); height: parent.height; radius: 1
                color: chip.valueColor
            }
        }
    }

    compactRepresentation: RowLayout {
        spacing: Kirigami.Units.smallSpacing
        Chip {
            label: "LLM"; wantsProcesses: false
            visible: root.localModels.length > 0
            value: root.localModels.length === 0 ? "off" : root.localModels.map(m => m.name).join(" + ")
            valueColor: root.localModels.length === 0 ? Kirigami.Theme.disabledTextColor : Kirigami.Theme.positiveTextColor
            Section { heading: "Local model"; detail: root.modelDetail; key: "" }
        }
        Chip {
            label: "CPU"; value: root.pct(cpuUse.value) + (root.num(cpuTemp.value) > 0 ? " " + Math.round(cpuTemp.value) + "°" : "")
            fraction: root.num(cpuUse.value) / 100
            valueColor: root.levelColor(Math.max(root.num(cpuUse.value), root.num(cpuTemp.value) + 5), 80, 95)
            Section { heading: "CPU"; detail: root.cpuDetail; key: "cpu" }
        }
        Chip {
            label: "RAM"; value: root.bytes(memUsed.value)
            fraction: root.memPct / 100; valueColor: root.levelColor(root.memPct, 75, 90)
            Section { heading: "Memory"; detail: root.memDetail; key: "mem" }
        }
        Chip {
            label: "GPU"; value: root.pct(gpuUse.value) + (root.num(gpuTemp.value) > 0 ? " " + Math.round(gpuTemp.value) + "°" : "")
            fraction: root.num(gpuUse.value) / 100
            valueColor: root.levelColor(root.num(gpuTemp.value), 80, 88)
            Section { heading: "GPU"; detail: root.gpuDetail; key: "vram" }
        }
        Chip {
            label: "VRAM"; value: root.bytes(vramUsed.value)
            fraction: root.vramPct / 100; valueColor: root.levelColor(root.vramPct, 80, 92)
            Section { heading: "GPU memory"; detail: root.gpuDetail; key: "vram" }
        }
        Chip {
            label: "NET"; minWidth: Kirigami.Units.gridUnit * 8; value: "↓" + root.bytes(netDown.value) + " ↑" + root.bytes(netUp.value)
            Section { heading: "Network"; detail: root.netDetail; key: "net" }
        }
        Repeater {
            model: root.panelDisks.length
            Chip {
                required property int index
                readonly property var d: root.panelDisks[index] || ({ name: "", pct: 0, free: 0 })
                label: d.name.toUpperCase(); wantsProcesses: false
                value: d.pct + "%  " + root.bytes(d.free) + " free"
                fraction: d.pct / 100; valueColor: root.levelColor(d.pct, 80, 90)
                DiskList {}
            }
        }
        Chip {
            label: "KB"; wantsProcesses: false
            value: root.keyboardHalves[0].label + " " + root.batteryText(root.kbLevel(0)) + (root.kbCharging(0) ? "⚡" : "") + "  " + root.keyboardHalves[1].label + " " + root.batteryText(root.kbLevel(1)) + (root.kbCharging(1) ? "⚡" : "")
            valueColor: root.batteryColor(Math.min(root.kbLevel(0) ?? 100, root.kbLevel(1) ?? 100))
            Section { heading: "Keyboard battery"; detail: root.kbDetail; key: "" }
        }
        Chip {
            label: "MOUSE"; wantsProcesses: false
            value: root.batteryText(root.mouseLevel) + (root.mouse.ok && root.mouse.charging ? "⚡" : "")
            valueColor: root.mouse.ok ? root.batteryColor(root.mouseLevel) : Kirigami.Theme.disabledTextColor
            Section { heading: "Mouse battery"; detail: root.mouseDetail; key: "" }
        }
    }

    // ---- click: everything at once --------------------------------------
    fullRepresentation: Item {
        Layout.preferredWidth: grid.implicitWidth + Kirigami.Units.largeSpacing * 2
        Layout.preferredHeight: grid.implicitHeight + Kirigami.Units.largeSpacing * 2
        Layout.minimumWidth: Layout.preferredWidth
        Layout.minimumHeight: Kirigami.Units.gridUnit * 24
        GridLayout {
            id: grid
            anchors { fill: parent; margins: Kirigami.Units.largeSpacing }
            columns: 4
            columnSpacing: Kirigami.Units.gridUnit
            rowSpacing: Kirigami.Units.largeSpacing
            Section { heading: "CPU"; detail: root.cpuDetail; key: "cpu"; fraction: root.num(cpuUse.value) / 100 }
            Section { heading: "Memory"; detail: root.memDetail; key: "mem"; fraction: root.memPct / 100 }
            Section { heading: "GPU"; detail: root.gpuDetail; key: "vram"; fraction: root.vramPct / 100 }
            Section { heading: "Network and disk"; detail: root.netDetail; key: "net" }
            DiskList {}
            Section { heading: "Keyboard battery"; detail: root.kbDetail; key: "" }
            Section { heading: "Mouse battery"; detail: root.mouseDetail; key: "" }
            Section { heading: "Local model"; detail: root.modelDetail; key: "" }
        }
    }
}
