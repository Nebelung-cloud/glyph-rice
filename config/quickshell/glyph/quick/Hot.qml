import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs

// горячий край: курсор задержался у правого края — быстрые настройки выезжают (Quick.peek).
// LazyLoader: когда quickHover выключен, окно Quick уже открыто или на экране полноэкранное приложение — PanelWindow и его QSGRenderThread не создаются
Scope {
    id: root

    required property var screen
    property bool suppressed: false
    signal triggered(var targetScreen)

    readonly property bool fullscreen: Hyprland.monitorFor(screen)?.activeWorkspace?.hasFullscreen ?? false
    readonly property bool want: Theme.state.quickHover && !suppressed && !fullscreen

    LazyLoader {
        active: root.want
        component: PanelWindow {
            screen: root.screen
            anchors { right: true; bottom: true }
            implicitWidth: 2
            implicitHeight: Math.round((root.screen?.height ?? 1080) * 0.8)
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.namespace: "glyph-hot"

            HoverHandler { id: hov; onHoveredChanged: hovered ? dwell.restart() : dwell.stop() }
            Timer { id: dwell; interval: 150; onTriggered: if (hov.hovered) root.triggered(root.screen) }
        }
    }
}
