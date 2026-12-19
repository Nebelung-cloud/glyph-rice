import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Hyprland
import Quickshell.Networking
import Quickshell.Services.Notifications
import Quickshell.Wayland
import qs
import qs.components
import qs.settings
import qs.services

// быстрые настройки: Super+A или клик по трею. Панель 470 у правого края, прижата к низу, выезжает справа: часы, пилюли Wi-Fi/Bluetooth,
// круглые плитки, слайдеры (залитое — белая пилюля, пустое — точки), мини-плеер, уведомления. Окна за ней гаснут на 35%
PanelWindow {
    id: root

    signal mirrorRequested
    signal powerRequested
    signal settingsRequested
    signal portalRequested

    property bool shown: false
    // peeked — открыта наведением на правый край (Hot): клавиатуру не забирает (кроме ввода пароля Wi-Fi), курсор ушёл с панели — закрывается сама
    property bool peeked: false
    property bool entered: false
    readonly property bool pointerHere: seen.hovered || keep.hovered || edge.hovered
    onPointerHereChanged: if (shown && pointerHere) entered = true
    readonly property bool dragging: briSl.dragging || volSl.dragging || bodyScroll.dragging || notes.dragging || !!(pickerLoader.item?.dragging)
    readonly property bool typing: !!(pickerLoader.item?.ask)
    function focusScreen() { return Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? null; }
    function open() { screen = focusScreen(); peeked = false; shown = true; }
    function toggle() { if (!shown) screen = focusScreen(); peeked = false; shown = !shown; }
    function close() { shown = false; }
    function peek(targetScreen) {
        if (shown) return;
        if (targetScreen) screen = targetScreen;
        peeked = true;
        shown = true;
    }
    // открытый список: "wifi" | "bt" — под пилюлями (Picker), "rec" — под плитками (Rec), "" — ничего
    property string pick: ""
    onShownChanged: if (shown) { entered = pointerHere; shrinkHold.stop(); Sys.earRun([]); Sys.refreshStatus(); } else { entered = false; shrinkHold.stop(); pick = ""; bodyScroll.contentY = 0; }
    onPickChanged: bodyScroll.contentY = 0
    // при сворачивании Picker/Rec/уведомлений панель уезжает вниз из-под курсора — даём паузу, чтобы не закрыть peek сразу
    Timer { id: shrinkHold; interval: Theme.t + 300 }
    // курсор 500мс вне панели и полосы Hot — закрываем (пока не тянут слайдер/список и не вводят пароль Wi-Fi)
    Timer { interval: 500; running: root.shown && root.peeked && root.entered && !keep.hovered && !edge.hovered && !root.dragging && !root.typing && !shrinkHold.running; onTriggered: root.close() }
    // страховка на мультимониторе: если курсор ушёл на другой экран до маппинга окна, wl_pointer.enter не придёт
    Timer { interval: 900; running: root.shown && root.peeked && !root.entered && !root.dragging && !root.typing; onTriggered: root.close() }

    property real t: shown ? 1 : 0
    Behavior on t { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }

    visible: t > 0
    anchors { left: true; right: true; top: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shown && (!peeked || typing) ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "glyph-quick"

    readonly property var wifi: Sys.wifiDev
    readonly property var net: Sys.wifiNet
    readonly property var bt: Bluetooth.defaultAdapter
    readonly property var btDev: Bluetooth.devices.values.find(d => d.connected) ?? null
    readonly property real topClear: Theme.state.barAt === "top" && Theme.scr(root.screen?.name, "bar") ? 78 : 0
    SystemClock { id: clock; enabled: root.visible; precision: SystemClock.Minutes }

    Rectangle {
        anchors.fill: parent
        color: Theme.bg
        opacity: (Theme.isGlass("quick") ? 0.25 : 0.35) * root.t
        MouseArea { anchors.fill: parent; onClicked: root.close() }
    }

    GlassWall {
        id: quickGlass
        active: Theme.isGlass("quick") && root.visible
        screenName: root.screen?.name ?? ""
        screenW: stage.width
        screenH: stage.height
    }

    Stage {
        id: stage
        HoverHandler { id: seen }
        // зона наведения: панель и полоса до края экрана — курсор у самого края не считается «ушёл», иначе она закрылась бы
        // и тут же открылась. Панель внутри зоны, а не соседом: HoverHandler кнопки (клетки режимов, строки Picker) гасит
        // наведение соседа под собой, а предка — нет
        Item {
            anchors { right: parent.right; bottom: parent.bottom }
            width: panel.width + panel.anchors.rightMargin
            height: panel.height + 14
            HoverHandler { id: keep }
            Rectangle {
                id: panel
                readonly property real maxH: Math.max(200, stage.height - root.topClear - 28)
                readonly property real bodyMax: Math.max(0, maxH - 44 - header.height - 16)
                property real _lastH: 0
                anchors { right: parent.right; rightMargin: 14 - 24 * (1 - root.t); bottom: parent.bottom; bottomMargin: 14 }
                width: 470
                height: Math.min(maxH, header.height + 16 + col.height + 44)
                onHeightChanged: {
                    if (height < _lastH && root.shown && root.peeked && root.entered) shrinkHold.restart();
                    _lastH = height;
                }
                opacity: root.t
                radius: Theme.corner(36)
                color: quickGlass.ready ? "transparent" : Theme.surf("quick", false)
                border { width: quickGlass.ready ? 0 : 1; color: Theme.rim("quick") }
                Glass {
                    wall: quickGlass
                    part: "quick"
                    rad: panel.radius
                    rx: stage.width - panel.width - panel.anchors.rightMargin
                    ry: stage.height - panel.height - 14
                    sw: stage.width
                    sh: stage.height
                }
                focus: true
                Keys.onEscapePressed: root.close()
                MouseArea { anchors.fill: parent } // клик по панели не закрывает

                // шапка закреплена вверху панели и никогда не уезжает за край экрана при раскрытии Rec/Picker
                Item {
                    id: header
                    x: 22
                    y: 22
                    width: parent.width - 44
                    height: 54
                    Row {
                        x: 6
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 14
                        Num { anchors.verticalCenter: parent.verticalCenter; text: `${Theme.hh(clock.date)}:${Qt.formatTime(clock.date, "mm")}`; font.pixelSize: 44 }
                        Lb { anchors.verticalCenter: parent.verticalCenter; text: Qt.locale("en_US").toString(clock.date, "ddd d MMM") }
                    }
                    Row {
                        anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
                        spacing: 10
                        Round { icon: "\u{F0100}"; onClicked: { root.close(); root.mirrorRequested(); } }
                        Round { icon: "\u{F0493}"; onClicked: { root.close(); root.settingsRequested(); } } // настройки; шеллы — в их SHELL
                        Round { icon: "\u{F0425}"; onClicked: { root.close(); root.powerRequested(); } }
                    }
                }

                Flickable {
                    id: bodyScroll
                    x: 22
                    y: header.y + header.height + 16
                    width: parent.width - 44
                    height: Math.min(col.height, panel.bodyMax)
                    contentWidth: width
                    contentHeight: col.height
                    clip: contentHeight > height
                    interactive: contentHeight > height
                    boundsBehavior: Flickable.StopAtBounds
                    function clampScroll() {
                        const m = Math.max(0, contentHeight - height);
                        if (contentY > m) contentY = m;
                    }
                    onContentHeightChanged: clampScroll()
                    onHeightChanged: clampScroll()

                    Column {
                        id: col
                        width: parent.width
                        spacing: 16

                    Column {
                        id: netSection
                        width: parent.width
                        Row {
                            id: pills
                            width: parent.width
                            spacing: 12
                            Pill {
                                on: Networking.wifiEnabled
                                icon: on ? "\u{F05A9}" : "\u{F05AA}"
                                name: "Wi-Fi"
                                sub: !on ? "off" : (Networking.connectivity === NetworkConnectivity.Portal ? "sign in · " : "") + (root.net?.name ?? "no network")
                                picked: root.pick === "wifi"
                                onClicked: Networking.wifiEnabled = !Networking.wifiEnabled
                                onMenu: root.pick = picked ? "" : "wifi"
                            }
                            Pill {
                                on: root.bt?.enabled ?? false
                                icon: on ? "\u{F00AF}" : "\u{F00B2}"
                                name: "Bluetooth"
                                sub: !on ? "off" : root.btDev?.name ?? "on"
                                picked: root.pick === "bt"
                                onClicked: if (root.bt) root.bt.enabled = !root.bt.enabled
                                onMenu: root.pick = picked ? "" : "bt"
                            }
                        }
                        // список выезжает высотой, как уведомления; Picker грузится лениво только при выборе wifi/bt
                        Item {
                            id: pickerWrap
                            readonly property bool open: root.pick === "wifi" || root.pick === "bt"
                            readonly property real otherH: col.children
                                .filter(c => c.visible && c !== netSection && c !== notes)
                                .reduce((s, c) => s + (c === tileSection ? Math.max(0, c.height - recWrap.height) : c.height) + col.spacing, 0)
                            readonly property real pickerMax: !open ? 0
                                : Math.max(Math.min(260, Math.max(0, panel.bodyMax - 16 - pills.height)),
                                           panel.bodyMax - 16 - pills.height - otherH)
                            width: parent.width
                            height: open ? (pickerLoader.item?.height ?? 0) + 16 : 0
                            Behavior on height { enabled: Rules.moving; NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
                            visible: height > 0
                            clip: true
                            Loader {
                                id: pickerLoader
                                y: 16
                                width: parent.width
                                active: pickerWrap.open || pickerWrap.height > 0
                                sourceComponent: Picker {
                                    width: pickerLoader.width
                                    kind: root.pick
                                    onPortalRequested: root.portalRequested()
                                    max: pickerWrap.pickerMax
                                }
                            }
                        }
                    }

                    // наушники Nothing / CMF (Sys.ear): имя и заряд, под ними шумодав — клетки как у режимов питания
                    Column {
                        visible: !!Sys.ear
                        width: parent.width
                        spacing: 10
                        Item {
                            width: parent.width
                            height: 20
                            Lb { x: 6; text: Sys.buds?.name ?? "" }
                            Lb {
                                anchors.right: parent.right
                                rightPadding: 6
                                text: Sys.earBat.map(k => `${k} ${Sys.ear[k]}`).join(" · ")
                                color: Theme.fg
                            }
                        }
                        Rectangle {
                            id: anc
                            visible: Sys.ear?.mode !== undefined && Sys.ancModes.length > 0
                            width: parent.width
                            height: 54
                            radius: Theme.corner(27)
                            color: Theme.tile("quick")
                            readonly property real cell: (width - 12) / Math.max(1, Sys.ancModes.length)
                            readonly property int at: Sys.ancModes.findIndex(m => m[0] === Sys.ear?.mode)
                            Rectangle {
                                visible: anc.at >= 0
                                x: 6 + anc.cell * anc.at
                                y: 6
                                width: anc.cell
                                height: parent.height - 12
                                radius: height / 2
                                color: Theme.fg
                                Behavior on x { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
                            }
                            Repeater {
                                model: Sys.ancModes
                                Item {
                                    id: am
                                    required property var modelData
                                    required property int index
                                    x: 6 + anc.cell * index
                                    width: anc.cell
                                    height: anc.height
                                    Lb { anchors.centerIn: parent; text: am.modelData[1]; color: anc.at === am.index ? Theme.ink : Theme.grey }
                                    TapHandler { onTapped: Sys.setAnc(am.modelData[0]) }
                                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                                }
                            }
                        }
                    }

                    // плитки и настройки записи в общей колонке без spacing: отступ над Rec внутри recWrap, иначе col вставил бы свой рывком
                    Column {
                        id: tileSection
                        width: parent.width

                        Grid {
                            width: parent.width
                            columns: 4
                            rowSpacing: 14
                            Tile { icon: "\u{F009B}"; name: "dnd"; on: Theme.state.dnd; onClicked: Theme.state.dnd = !Theme.state.dnd }
                            Tile { icon: "\u{F0594}"; name: "night"; on: Sys.night; onClicked: Sys.toggleNight() }
                            Tile { icon: "\u{F001D}"; name: "airplane"; on: Sys.air; onClicked: Sys.toggleAir() }
                            Tile { icon: "\u{F0176}"; name: "caffeine"; on: Sys.caffeine; onClicked: Sys.caffeine = !Sys.caffeine }
                            Tile { icon: on ? "\u{F036C}" : "\u{F036D}"; name: "mic"; on: Sys.micOn; onClicked: Sys.toggleMic() }
                            Tile { icon: "\u{F044A}"; name: "record"; on: Sys.rec; picked: root.pick === "rec"; onClicked: { if (!Sys.rec && Theme.state.recArea) root.close(); Sys.toggleRec(); } onMenu: root.pick = picked ? "" : "rec" }
                            Tile { icon: "\u{F0483}"; name: "vpn"; on: Sys.vpn; onClicked: Sys.toggleVpn() }
                            Tile { icon: "\u{F050E}"; name: "dark"; on: !Theme.light; onClicked: Theme.setLight(!Theme.light) }
                        }

                        // настройки записи выезжают высотой, как список сетей/устройств; Rec грузится лениво
                        Item {
                            id: recWrap
                            readonly property bool open: root.pick === "rec"
                            width: parent.width
                            height: open ? (recLoader.item?.height ?? 0) + 16 : 0
                            Behavior on height { enabled: Rules.moving; NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
                            visible: height > 0
                            clip: true
                            Loader {
                                id: recLoader
                                y: 16
                                width: parent.width
                                active: recWrap.open || recWrap.height > 0
                                sourceComponent: Rec { width: recLoader.width; visible: true; onStart: { if (!Sys.rec && Theme.state.recArea) root.close(); Sys.toggleRec(); } }
                            }
                        }
                    }

                    Slider { id: briSl; icon: "\u{F00E0}"; visible: Sys.hasBri; value: Sys.bri; onMoved: v => Sys.setBri(v) }
                    Slider { id: volSl; icon: Sys.muted ? "\u{F075F}" : "\u{F057E}"; value: Sys.muted ? 0 : Sys.vol; onMoved: v => Sys.setVol(v) }

                    // режим питания, как в caelestia: четыре клетки, белая заливка переезжает к выбранной; засечки — сила.
                    // ultra — ещё 60 Гц и без анимаций, blur и теней (Rules.modes)
                    // справа — игровой режим, как в caelestia (Rules.store.game): без анимаций, blur, теней и зазоров, tearing
                    Row {
                        width: parent.width
                        spacing: 12
                        Rectangle {
                            id: modes
                            width: parent.width - game.width - 12
                            height: 54
                            radius: Theme.corner(27)
                            color: Theme.tile("quick")
                            readonly property real cell: (width - 12) / Rules.modeCount
                            Rectangle {
                                x: 6 + modes.cell * Rules.mode
                                y: 6
                                width: modes.cell
                                height: parent.height - 12
                                radius: height / 2
                                color: Theme.fg
                                Behavior on x { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
                            }
                            Repeater {
                                model: Rules.modeCount
                                Item {
                                    id: mc
                                    required property int index
                                    readonly property bool on: Rules.mode === index
                                    x: 6 + modes.cell * index
                                    width: modes.cell
                                    height: modes.height
                                    Row {
                                        anchors.centerIn: parent
                                        spacing: 10
                                        Row {
                                            anchors.verticalCenter: parent.verticalCenter
                                            spacing: 3
                                            Repeater {
                                                model: 4
                                                Rectangle {
                                                    required property int index
                                                    anchors.bottom: parent.bottom
                                                    width: 4
                                                    height: 6 + index * 4
                                                    radius: 2
                                                    color: index <= mc.index ? (mc.on ? Theme.ink : Theme.fg) : (mc.on ? Theme.mute : Theme.s3)
                                                }
                                            }
                                        }
                                        Lb { anchors.verticalCenter: parent.verticalCenter; text: Rules.modes[mc.index].short; color: mc.on ? Theme.ink : Theme.grey }
                                    }
                                    TapHandler { onTapped: Rules.setMode(mc.index) }
                                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                                }
                            }
                        }
                        Rectangle {
                            id: game
                            width: 54
                            height: 54
                            radius: 27
                            color: Rules.store.game ? Theme.fg : Theme.tile("quick")
                            Behavior on color { ColorAnimation { duration: Theme.t } }
                            Icon { anchors.centerIn: parent; text: "\u{F0297}"; font.pixelSize: 22; color: Rules.store.game ? Theme.ink : Theme.fg }
                            TapHandler { onTapped: Rules.store.game = !Rules.store.game }
                            HoverHandler { cursorShape: Qt.PointingHandCursor }
                        }
                    }

                    // мини-плеер
                    Rectangle {
                        visible: !!Media.player
                        width: parent.width
                        height: 86
                        radius: Theme.corner(30)
                        color: Theme.tile("quick")
                        Art { id: mart; x: 12; anchors.verticalCenter: parent.verticalCenter; width: 62; height: 62; step: 4; url: root.visible ? (Media.player?.trackArtUrl ?? "") : "" }
                        Column {
                            anchors { left: mart.right; leftMargin: 16; right: mctl.left; rightMargin: 16; verticalCenter: parent.verticalCenter }
                            Text { textFormat: Text.PlainText; width: parent.width; maximumLineCount: 1; elide: Text.ElideRight; text: Media.title || "Nothing on"; font { family: Theme.ui; pixelSize: 16; weight: Font.DemiBold } color: Theme.fg }
                            Text { textFormat: Text.PlainText; width: parent.width; maximumLineCount: 1; elide: Text.ElideRight; text: Media.artist; font { family: Theme.ui; pixelSize: 13 } color: Theme.grey }
                        }
                        Controls { id: mctl; anchors { right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter } size: 20; play: 44 }
                    }

                    Item {
                        width: parent.width
                        height: 20
                        Lb { x: 6; text: `notifications · ${Notes.list.length}` }
                        Lb {
                            anchors.right: parent.right
                            rightPadding: 6
                            visible: Notes.list.length > 0
                            text: "clear all"
                            color: Theme.fg
                            TapHandler { onTapped: Notes.clear() }
                        }
                    }

                    // карточки уведомлений, свежие сверху; не влезли — листаются
                    ListView {
                        id: notes
                        width: parent.width
                        height: Math.max(0, Math.min(shown, Math.max(Math.min(220, panel.bodyMax), panel.bodyMax - y)))
                        visible: shown > 0
                        property real shown: contentHeight
                        Behavior on shown { enabled: Rules.moving; NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
                        clip: true
                        spacing: 10
                        model: Notes.list.slice().reverse()
                        boundsBehavior: Flickable.StopAtBounds

                        delegate: Rectangle {
                            required property var modelData
                            readonly property var n: modelData
                            width: notes.width
                            height: body.height + 32
                            radius: Theme.corner(26)
                            color: Theme.tile("quick")
                            border { width: n.urgency === NotificationUrgency.Critical ? 1 : 0; color: Theme.red }

                            Rectangle {
                                x: 18
                                y: 16
                                width: 42
                                height: 42
                                radius: 21
                                color: Theme.s3
                                Icon { anchors.centerIn: parent; text: "\u{F009A}"; visible: !nicon.visible }
                                Image {
                                    id: nicon
                                    anchors.centerIn: parent
                                    width: 24
                                    height: 24
                                    asynchronous: true
                                    visible: status === Image.Ready
                                    source: n.appIcon ? Quickshell.iconPath(n.appIcon, true) : ""
                                    sourceSize: Qt.size(24, 24)
                                    layer.enabled: true
                                    layer.effect: Dm { step: 2 }
                                }
                            }
                            Column {
                                id: body
                                x: 74
                                y: 16
                                width: parent.width - x - 18
                                Lb { width: parent.width; elide: Text.ElideRight; text: `${n.appName || "app"} · ${Notes.ago(n, clock.date.getTime())}`; px: 11 }
                                Text { textFormat: Text.PlainText; width: parent.width; elide: Text.ElideRight; text: n.summary; font { family: Theme.ui; pixelSize: 15; weight: Font.DemiBold } color: Theme.fg }
                                Text {
                                    width: parent.width
                                    visible: !!n.body
                                    topPadding: 2
                                    wrapMode: Text.Wrap
                                    maximumLineCount: 3
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    text: n.body
                                    font { family: Theme.ui; pixelSize: 14 }
                                    color: Theme.grey
                                }
                            }
                            // клик — действие по умолчанию (если есть) и убрать. invoke() сам закрывает уведомление, а с ним
                            // и эту карточку — дальше только через свою ссылку, и dismiss, лишь если ещё живо
                            TapHandler {
                                onTapped: {
                                    const it = n;
                                    it.actions.find(a => a.identifier === "default")?.invoke();
                                    if (it.tracked) it.dismiss();
                                }
                            }
                        }
                    }
                    }
                }
            }
        }
    }
    // полоса Hot: панель ложится поверх неё, курсор на ней держит панель, как и сама панель
    Item {
        anchors { right: parent.right; bottom: parent.bottom }
        width: 2
        height: Math.round(parent.height * 0.8)
        HoverHandler { id: edge }
    }

    // круглая кнопка в шапке
    component Round: Rectangle {
        property string icon
        signal clicked
        width: 44
        height: 44
        radius: 22
        color: Theme.tile("quick")
        Icon { anchors.centerIn: parent; text: parent.icon }
        TapHandler { onTapped: parent.clicked() }
    }
    // пилюля: вкл — белая, текст чёрный. Правый клик — список сетей/устройств, шеврон показывает, открыт ли
    component Pill: Rectangle {
        id: pill
        property bool on
        property bool picked
        signal menu
        property string icon
        property string name
        property string sub
        signal clicked
        width: (col.width - 12) / 2
        height: 76
        radius: Theme.corner(38)
        color: on ? Theme.fg : Theme.tile("quick")
        Behavior on color { ColorAnimation { duration: Theme.t } }
        Rectangle {
            id: pi
            x: 12
            anchors.verticalCenter: parent.verticalCenter
            width: 52
            height: 52
            radius: 26
            color: pill.on ? Theme.ink : Theme.s3
            Icon { anchors.centerIn: parent; text: pill.icon; font.pixelSize: 22 }
        }
        Column {
            anchors { left: pi.right; leftMargin: 12; right: chev.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
            Text { text: pill.name; font { family: Theme.ui; pixelSize: 16; weight: Font.DemiBold } color: pill.on ? Theme.ink : Theme.fg }
            Text {
                width: parent.width
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: pill.sub
                font { family: Theme.mono; pixelSize: 11; letterSpacing: 0.9; capitalization: Font.AllUppercase }
                color: pill.on ? Theme.ink : Theme.fg
                opacity: 0.6
            }
        }
        Icon {
            id: chev
            anchors { right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter }
            text: "\u{F0140}"
            font.pixelSize: 18
            color: pill.on ? Theme.ink : Theme.fg
            opacity: pill.picked ? 1 : 0.4
            rotation: pill.picked ? 180 : 0
            Behavior on rotation { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
        }
        TapHandler { onTapped: pill.clicked() }
        TapHandler { acceptedButtons: Qt.RightButton; onTapped: pill.menu() }
    }
    // круглая плитка 68: вкл — белый круг. Правый клик — menu (у record — настройки записи), открыто — подпись белая
    component Tile: Column {
        id: tile
        property bool on
        property bool picked
        signal menu
        property string icon
        property string name
        signal clicked
        width: col.width / 4
        spacing: 8
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: 68
            height: 68
            radius: 34
            color: tile.on ? Theme.fg : Theme.tile("quick")
            Behavior on color { ColorAnimation { duration: Theme.t } }
            Icon { anchors.centerIn: parent; text: tile.icon; font.pixelSize: 24; color: tile.on ? Theme.ink : Theme.fg }
            TapHandler { onTapped: tile.clicked() }
            TapHandler { acceptedButtons: Qt.RightButton; onTapped: tile.menu() }
        }
        Lb { anchors.horizontalCenter: parent.horizontalCenter; text: tile.name; px: 10; color: tile.picked ? Theme.fg : Theme.grey }
    }
    // слайдер: залитая часть — белая пилюля с иконкой, пустая — ряд точек
    component Slider: Rectangle {
        id: sl
        property real value
        property string icon
        signal moved(real v)
        readonly property real shown: area.pressed ? area.v : value
        readonly property bool dragging: area.pressed
        width: col.width
        height: 54
        radius: Theme.corner(27)
        color: Theme.tile("quick")
        // пустая часть — точки шагом 11. Не svg-плиткой: она растрируется в 11px и мылится масштабом холста
        Row {
            x: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 11 - 2.8
            Repeater {
                model: Math.max(0, Math.floor((sl.width - 20) / 11) + 1)
                Rectangle { width: 2.8; height: 2.8; radius: 1.4; color: Theme.mute }
            }
        }
        Rectangle {
            width: Math.max(height, sl.width * sl.shown)
            height: parent.height
            radius: Theme.corner(27)
            color: Theme.fg
            Icon { x: 18; anchors.verticalCenter: parent.verticalCenter; text: sl.icon; font.pixelSize: 21; color: Theme.ink }
        }
        Rectangle {
            anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
            width: val.width + 16
            height: val.height + 8
            radius: Theme.corner(10)
            color: Theme.s2
            Lb { id: val; anchors.centerIn: parent; text: Math.round(sl.shown * 100) }
        }
        MouseArea {
            id: area
            property real v
            property real wacc: 0
            anchors.fill: parent
            preventStealing: true
            function set(x) { v = Math.max(0, Math.min(1, x / width)); sl.moved(v); }
            onPressed: e => set(e.x)
            onPositionChanged: e => set(e.x)
            // колесо: засечка — 5 %, тачпад (у него фаза жеста, у колеса нет) вчетверо медленнее, иначе свайп — полшкалы.
            // Копим до 2 %: мелкие шаги тачпада съедает округление подсветки, и каждый пускал бы brightnessctl.
            // Направление — пальцев, как у Slider в Qt: natural scroll (inverted) не разворачивает, вправо и от себя — больше
            onWheel: e => {
                wacc += (e.inverted ? -1 : 1) * (e.angleDelta.y || -e.angleDelta.x) / 120 * 0.05 * (e.phase === Qt.NoScrollPhase ? 1 : 0.25);
                if (Math.abs(wacc) < 0.02)
                    return;
                sl.moved(Math.max(0, Math.min(1, sl.shown + wacc)));
                wacc = 0;
            }
        }
    }
}
