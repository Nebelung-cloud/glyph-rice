import QtQuick
import QtMultimedia
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import qs

PanelWindow {
    id: root
    property bool shown: false
    visible: shown
    function open() { shown = true; }
    function close() { shown = false; }
    function toggle() { shown ? close() : open(); }

    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.namespace: "glyph-mirror"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region { item: frame }

    property bool wide: false
    property bool flipped: true
    property real size: 300
    property real leftEdge: width - frame.width - 24
    property real topEdge: (height - frame.height) / 2

    MediaDevices { id: devices }
    function preferredIndex(inputs, fallback) {
        const virtual = /dummy video|v4l2loopback|virtual camera|virtualcam/i;
        let first = -1;
        for (let i = 0; i < inputs.length; ++i) {
            if (virtual.test(inputs[i].description)) continue;
            if (inputs[i].isDefault) return i;
            if (first < 0) first = i;
        }
        return first >= 0 ? first : fallback;
    }
    property int selected: -1
    readonly property int index: selected >= 0 && selected < devices.videoInputs.length
        ? selected : preferredIndex(devices.videoInputs, -1)
    Connections {
        target: devices
        function onVideoInputsChanged() { root.selected = -1; }
    }

    ClippingRectangle {
        id: frame
        readonly property real ratio: root.wide ? 1.6 : 1
        height: Math.min(root.size, root.height, root.width / ratio)
        width: height * ratio
        x: Math.max(0, Math.min(root.leftEdge, root.width - width))
        y: Math.max(0, Math.min(root.topEdge, root.height - height))
        radius: 20
        color: Theme.s1

        CaptureSession {
            camera: Camera {
                id: cam
                cameraDevice: root.index >= 0 ? devices.videoInputs[root.index] : devices.defaultVideoInput
                active: root.visible && root.index >= 0
                onActiveChanged: if (active) console.info("Mirror camera:", cameraDevice.description)
            }
            videoOutput: preview
        }
        VideoOutput {
            id: preview
            anchors.fill: parent
            fillMode: VideoOutput.PreserveAspectCrop
            transform: Scale { origin.x: preview.width / 2; xScale: root.flipped ? -1 : 1 }
        }
        Text {
            anchors.centerIn: parent
            width: parent.width - 32
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            color: Theme.fg
            font.family: Theme.ui
            visible: root.index < 0 || !cam.active || !!cam.errorString
            text: root.index < 0 ? (devices.videoInputs.length ? "Choose a camera" : "No camera found") : cam.errorString || (cam.cameraDevice.description ? "Starting camera…" : "No camera found")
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

        ActionChip {
            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.topMargin: 10
            visible: (hover.hovered || root.index < 0) && !drag.pressed
                && (devices.videoInputs.length > 1 || (root.index < 0 && devices.videoInputs.length > 0))
            width: Math.min(frame.width - 20, 240)
            label: root.index < 0 ? "Select camera" : "↻  " + cam.cameraDevice.description
            onClicked: root.selected = (root.index + 1) % devices.videoInputs.length
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 12
            spacing: 6
            visible: hover.hovered && !drag.pressed
            ActionChip { label: root.wide ? "1:1" : "16:10"; onClicked: root.wide = !root.wide }
            ActionChip { label: "Flip"; onClicked: root.flipped = !root.flipped }
            ActionChip { label: "×"; danger: true; onClicked: root.close() }
        }
    }

    component ActionChip: Rectangle {
        required property string label
        property bool danger: false
        signal clicked()
        width: danger ? 34 : 54
        height: 34
        radius: 17
        color: danger ? Theme.red : hit.containsMouse ? Theme.fg : Theme.s2
        Text {
            anchors.centerIn: parent
            width: parent.width - 8
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: parent.label
            font.family: Theme.ui
            font.pixelSize: parent.danger ? 21 : 13
            color: parent.danger ? "white" : hit.containsMouse ? Theme.ink : Theme.fg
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
