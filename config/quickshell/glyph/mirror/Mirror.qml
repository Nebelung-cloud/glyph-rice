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
            camera: Camera { id: cam; active: root.visible }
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
            visible: !cam.active || !!cam.errorString
            text: cam.errorString || (cam.cameraDevice.description ? "Starting camera…" : "No camera found")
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
