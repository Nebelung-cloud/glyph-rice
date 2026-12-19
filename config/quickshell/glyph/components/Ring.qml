import QtQuick
import qs
import qs.settings

// кольцо из n точек-светодиодов, горит доля f по часовой от 12. Одна анимация shown вместо 4×n QObject на каждое кольцо;
// когда кольцо скрыто или анимации выключены (ultra/game/!motion), shown прыгает мгновенно без 120 Гц тиков
Item {
    id: root

    property int n: 44
    property real f: 1
    property real dot: 6
    property color on: Theme.fg
    property color off: Theme.s3
    property bool animate: true
    property real shown: Number.isFinite(f) ? Math.max(0, Math.min(1, f)) : 0
    Behavior on shown {
        enabled: root.visible && root.animate && Rules.moving
        NumberAnimation { duration: Math.min(480, Math.max(140, root.n * 8)); easing.type: Easing.OutCubic }
    }

    Repeater {
        model: root.n

        Rectangle {
            required property int index
            readonly property real a: index / root.n * 2 * Math.PI - Math.PI / 2
            readonly property real k: Math.max(0, Math.min(1, root.shown * root.n - index))
            x: root.width / 2 * (1 + Math.cos(a)) - width / 2
            y: root.height / 2 * (1 + Math.sin(a)) - height / 2
            width: root.dot
            height: root.dot
            radius: root.dot / 2
            color: k <= 0 ? root.off : k >= 1 ? root.on
                : Qt.rgba(root.off.r + (root.on.r - root.off.r) * k,
                          root.off.g + (root.on.g - root.off.g) * k,
                          root.off.b + (root.on.b - root.off.b) * k,
                          root.off.a + (root.on.a - root.off.a) * k)
        }
    }
}
