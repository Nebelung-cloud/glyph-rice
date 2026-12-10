import QtQuick
import qs

// подложка матового стекла Nothing OS 5 (Lucent) из закэшированной текстуры GlassWall.
// Повторяет форму родительского Rectangle (rad) и подхватывает wallLook/wallBright, тонировку и 1px кромку
Item {
    id: root

    required property var wall // GlassWall того же окна
    property string part: ""
    property real rad: 0
    property real rx: 0
    property real ry: 0
    property real sw: 1920
    property real sh: 1080
    property color tint: Theme.surf(part, true)
    property color rim: Theme.rim(part)
    Behavior on tint { enabled: root.visible; ColorAnimation { duration: Theme.t } }
    Behavior on rim { enabled: root.visible; ColorAnimation { duration: Theme.t } }

    anchors.fill: parent
    z: -1
    visible: !!wall && wall.ready

    Loader {
        anchors.fill: parent
        active: root.visible
        sourceComponent: ShaderEffect {
            readonly property var src: root.wall.source
            readonly property size size: Qt.size(width, height)
            readonly property vector4d uvRect: Qt.vector4d(
                root.rx / Math.max(1, root.sw),
                root.ry / Math.max(1, root.sh),
                width / Math.max(1, root.sw),
                height / Math.max(1, root.sh)
            )
            readonly property color tint: root.tint
            readonly property color rim: root.rim
            readonly property color lo: Theme.light ? Theme.fg : Theme.bg
            readonly property color hi: Theme.light ? Theme.bg : Theme.fg
            readonly property color bg: Theme.bg
            readonly property real rad: root.rad
            readonly property real mono: Theme.state.wallLook < 2 ? 1 : 0
            readonly property real bright: Theme.state.wallBright / 100
            fragmentShader: Qt.resolvedUrl("shaders/glass.frag.qsb")
        }
    }
}
