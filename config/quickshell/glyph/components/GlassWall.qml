import QtQuick
import QtQuick.Effects
import qs
import qs.settings

// 1-раз размытая мини-копия обоев (320×H, live: false) для нативного стекла Lucent.
// Считается один раз при загрузке/смене обоев (0 ms на кадр вместо Hyprland blur на 2880×1800 @ 120 Гц)
Item {
    id: root

    property bool active: false
    property string screenName: ""
    property real screenW: 1920
    property real screenH: 1080
    readonly property string wallPath: Theme.wallSrc(Theme.scr(screenName, "wall"))
    readonly property bool want: active && !!wallPath && Rules.blurOn
    readonly property alias source: src
    property bool ready: false

    width: 320
    height: Math.max(1, Math.round(320 * screenH / Math.max(1, screenW)))
    // сам контейнер остаётся visible: true, чтобы MultiEffect рендерился; host скрывает ShaderEffectSource(hideSource: true)

    onWantChanged: {
        ready = false;
        if (want && img.status === Image.Ready) bake.restart();
    }
    onWallPathChanged: ready = false
    onHeightChanged: if (want && img.status === Image.Ready) bake.restart()
    Component.onCompleted: if (want && img.status === Image.Ready) bake.restart()

    Item {
        id: host
        anchors.fill: parent
        visible: root.want

        Image {
            id: img
            anchors.fill: parent
            visible: false
            source: root.want ? Theme.url(root.wallPath) : ""
            cache: true // 320×H (~250 KB) делится между всеми окнами вместо декода JPEG с диска на каждый попап
            fillMode: Image.PreserveAspectCrop
            sourceSize: Qt.size(Math.max(320, Math.round(root.height * 2)), Math.max(220, root.height))
            asynchronous: true
            onSourceChanged: if (status === Image.Ready && root.want) bake.restart()
            onStatusChanged: {
                if (status === Image.Ready && root.want) bake.restart();
                else if (status !== Image.Ready) root.ready = false;
            }
        }
        MultiEffect {
            anchors.fill: parent
            source: img
            blurEnabled: true
            blur: 0.85
            blurMax: 32
            autoPaddingEnabled: false
        }
    }

    ShaderEffectSource {
        id: src
        sourceItem: root.want ? host : null
        textureSize: Qt.size(root.width, root.height) // без DPR-оверсэмплинга для размытой подложки (−4× VRAM на 2× HiDPI)
        live: false
        hideSource: true
        smooth: true
    }

    Timer {
        id: bake
        interval: 16
        onTriggered: {
            if (!root.want || img.status !== Image.Ready) return;
            src.scheduleUpdate();
            root.ready = true;
        }
    }
}
