import QtQuick
import QtMultimedia
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import qs
import qs.settings

PanelWindow {
    id: root
    property bool shown: false
    visible: shown
    // Only the integrated shell supplies settings. Standalone previews stay isolated.
    property var settings: null
    function open() {
        const p = settings?.mirrorPrefs || {};
        crop = p.crop ?? 0;
        flipped = p.flipped ?? true;
        size = p.size ?? 300;
        if (p.x !== undefined) leftEdge = p.x;
        if (p.y !== undefined) topEdge = p.y;
        selected = -1;
        if (p.camera) {
            const inputs = devices.videoInputs;
            for (let i = 0; i < inputs.length; ++i)
                if (inputs[i].description === p.camera && !isVirtual(inputs[i])) { selected = i; break; }
        }
        shown = true;
    }
    function close() {
        const prev = settings?.mirrorPrefs || {};
        const laidOut = root.width > 0 && root.height > 0 && frame.width > 0;
        const x = laidOut ? frame.x : prev.x;
        const y = laidOut ? frame.y : prev.y;
        stopStream();
        if (settings && shown) {
            const next = { crop, flipped, size,
                camera: selected >= 0 && index >= 0 && !isVirtual(devices.videoInputs[index])
                    ? devices.videoInputs[index].description : "" };
            if (x !== undefined) next.x = x;
            if (y !== undefined) next.y = y;
            settings.mirrorPrefs = next;
        }
        shown = false;
    }
    function toggle() { shown ? close() : open(); }
    Component.onDestruction: stopStream()

    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.namespace: "glyph-mirror"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region { item: frame }

    property int crop: 0
    property bool flipped: true
    property real size: 300
    property real leftEdge: width - frame.width - 24
    property real topEdge: (height - frame.height) / 2

    MediaDevices { id: devices }
    function isVirtual(device) {
        return /dummy video|v4l2loopback|virtual camera|virtualcam/i.test(device.description);
    }
    function preferredIndex(inputs, fallback) {
        let first = -1;
        for (let i = 0; i < inputs.length; ++i) {
            if (isVirtual(inputs[i])) continue;
            if (inputs[i].isDefault) return i;
            if (first < 0) first = i;
        }
        return first >= 0 ? first : fallback;
    }
    property int selected: -1
    property var activeCameraId: null
    property string activeCameraDesc: ""
    readonly property int index: selected >= 0 && selected < devices.videoInputs.length
        ? selected : preferredIndex(devices.videoInputs, -1)
    Connections {
        target: devices
        function onVideoInputsChanged() {
            const inputs = devices.videoInputs;
            if (root.selected >= 0 && root.activeCameraDesc) {
                let match = inputs.findIndex(d => d.id === root.activeCameraId);
                if (match < 0) match = inputs.findIndex(d => d.description === root.activeCameraDesc && !root.isVirtual(d));
                if (match >= 0) {
                    root.selected = match;
                    return;
                }
            }
            root.selected = -1;
            root.activeCameraId = null;
            root.activeCameraDesc = "";
            root.restart();
        }
    }

    // Prefer detail at a usable frame rate. Avoid opening a 4K stream for a small preview.
    function bestFormat(formats) {
        let best = null, score = -1;
        for (const f of formats) {
            const w = f.resolution.width, h = f.resolution.height;
            // Loopback devices can advertise placeholder modes such as 2x1.
            if (w < 16 || h < 16 || Math.max(w, h) > 1920 || Math.min(w, h) > 1080) continue;
            const fps = f.maxFrameRate;
            if (fps < 15) continue;
            // Prefer 30 fps to a faster mode at the same resolution.
            const rank = (fps >= 24 ? 3000000 : 0) + w * h + Math.min(fps, 30) - (fps > 30 ? 0.5 : 0);
            if (rank > score) { score = rank; best = f; }
        }
        return best;
    }

    property cameraFormat automaticFormat
    property bool customFormat: false
    property bool waiting: false
    property bool failed: false
    function stopStream() {
        startLater.stop();
        watchdog.stop();
        waiting = false;
        failed = false;
        cam.stop();
        if (typeof preview.clearOutput === "function") preview.clearOutput();
    }
    function restart() {
        stopStream();
        if (visible && index >= 0) startLater.start();
    }
    onVisibleChanged: restart()
    onIndexChanged: if (visible) restart()
    Timer {
        id: startLater
        interval: 1
        onTriggered: {
            if (!root.visible || root.index < 0) return;
            const device = devices.videoInputs[root.index];
            root.activeCameraId = device.id;
            root.activeCameraDesc = device.description;
            cam.cameraDevice = device;
            const format = root.bestFormat(device.videoFormats);
            root.startStream(format);
        }
    }
    function startStream(format) {
        customFormat = !!format;
        cam.cameraFormat = format || automaticFormat;
        waiting = true;
        watchdog.restart();
        cam.start();
    }
    Connections {
        target: preview.videoSink
        enabled: root.waiting
        function onVideoFrameChanged() {
            if (!preview.videoSink.videoSize.width) return;
            root.waiting = false;
            watchdog.stop();
        }
    }
    Timer {
        id: watchdog
        interval: 4000
        onTriggered: {
            root.waiting = false;
            cam.stop();
            if (root.customFormat) root.startStream(null);
            else root.failed = true;
        }
    }

    ClippingRectangle {
        id: frame
        readonly property real ratio: root.crop === 0 ? 1 : root.crop === 1 ? 1.6
            : preview.sourceRect.height > 0 ? preview.sourceRect.width / preview.sourceRect.height : 1

        height: Math.min(root.size, root.height, root.width / ratio)
        width: height * ratio
        x: Math.max(0, Math.min(root.leftEdge, root.width - width))
        y: Math.max(0, Math.min(root.topEdge, root.height - height))
        radius: Theme.corner(20)
        color: Theme.s1

        CaptureSession {
            camera: Camera {
                id: cam
                onErrorOccurred: {
                    root.waiting = false;
                    watchdog.stop();
                    root.failed = true;
                }
            }
            videoOutput: preview
        }
        VideoOutput {
            id: preview
            anchors.fill: parent
            visible: !statusText.visible
            fillMode: VideoOutput.PreserveAspectCrop
            transform: Scale { origin.x: preview.width / 2; xScale: root.flipped ? -1 : 1 }
        }

        HoverHandler { id: hover }
        MouseArea {
            id: drag
            anchors.fill: parent
            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            property point offset
            onPressed: mouse => offset = Qt.point(mouse.x, mouse.y)
            onPositionChanged: mouse => {
                if (!pressed) return;
                root.leftEdge = frame.x + mouse.x - offset.x;
                root.topEdge = frame.y + mouse.y - offset.y;
            }
            onWheel: wheel => {
                root.size = Math.max(180, Math.min(720, root.size + wheel.angleDelta.y / 5));
            }
        }

        Column {
            anchors.centerIn: parent
            width: parent.width - 32
            spacing: 10
            Text {
                id: statusText
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                color: Theme.fg
                font.family: Theme.ui
                visible: root.index < 0 || root.failed || root.waiting || !cam.active || !!cam.errorString
                text: root.index < 0 ? (devices.videoInputs.length ? "Choose a camera" : "No camera found") : cam.errorString || (root.failed ? "No video signal" : "Starting camera…")
            }
            ActionChip {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: root.index >= 0 && !root.waiting && !startLater.running
                    && (root.failed || !!cam.errorString || !cam.active)
                label: "Retry"
                onClicked: root.restart()
            }
        }

        ActionChip {
            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.topMargin: 10
            visible: (hover.hovered || root.index < 0) && !drag.pressed
                && (devices.videoInputs.length > 1 || (root.index < 0 && devices.videoInputs.length > 0))
            width: Math.min(frame.width - 20, 240)
            label: root.index < 0 ? "Select camera" : "↻  " + devices.videoInputs[root.index].description
            onClicked: root.selected = (root.index + 1) % devices.videoInputs.length
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 12
            spacing: 6
            scale: Math.max(0, Math.min(1, (frame.width - 8) / width))
            opacity: hover.hovered && !drag.pressed ? 1 : 0
            visible: opacity > 0
            enabled: hover.hovered && !drag.pressed
            Behavior on opacity { enabled: Rules.moving; NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
            ActionChip { label: ["16:10", "Native", "1:1"][root.crop]; onClicked: root.crop = (root.crop + 1) % 3 }
            ActionChip { label: "Flip"; onClicked: root.flipped = !root.flipped }
            ActionChip { label: "×"; danger: true; onClicked: root.close() }
        }
    }

    component ActionChip: Rectangle {
        required property string label
        property bool danger: false
        signal clicked()
        width: danger ? 34 : 62
        height: 34
        radius: 17
        color: danger ? Theme.red : hit.containsMouse ? Theme.fg : Theme.s2
        Text {
            anchors.centerIn: parent
            width: parent.width - 8
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: parent.label
            font.family: Theme.ui
            font.pixelSize: parent.danger ? 21 : 13
            color: parent.danger ? Theme.on(Theme.red) : hit.containsMouse ? Theme.ink : Theme.fg
        }
        MouseArea {
            id: hit
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: parent.clicked()
        }
    }
}
