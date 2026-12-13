import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Hyprland
import Quickshell.Services.UPower
import Quickshell.Wayland
import qs
import qs.components
import qs.services
import qs.settings

// «домашний экран» на слое bottom, прозрачный: часы Doto, приветствие и бенто виджетов. Сетка, шар и обои — под ним, в Back.
// Под тайловым/полноэкранным окном через 6 с выгружаем само 2880×1800 окно (минус 1 QSGRenderThread и ~45–90 MB swapchain/VRAM);
// под плавающими окнами (pavucontrol, Rice, PiP) дом остаётся видимым позади
Scope {
    id: root

    required property var screen
    property bool enabled: true

    // дом виден, когда пуст воркспейс своего экрана, а не того, где фокус: работаешь на втором — дом первого живой
    function idle(s) { return (Hyprland.monitorFor(s)?.activeWorkspace?.toplevels.values.length ?? 0) === 0; }
    readonly property bool home: enabled && idle(screen)
    readonly property bool covered: Hyprland.monitorFor(screen)?.activeWorkspace?.toplevels.values.some(t => !(t.lastIpcObject?.floating ?? false)) ?? false
    readonly property bool wantWindow: enabled && !covered
    onWantWindowChanged: if (wantWindow) unmapT.stop(); else unmapT.restart()
    Timer { id: unmapT; interval: 6000 }

    // общие биндинги для всех домов (по экранам, где дом включён и воркспейс пуст)
    readonly property var homes: Quickshell.screens.filter(s => Theme.scr(s.name, "home") && idle(s))
    Binding { target: SysStats; property: "home"; value: root.homes.length > 0 }
    Binding { target: SysStats; property: "homeGpu"; value: root.homes.some(s => { const w = Theme.scr(s.name, "widgets"); return w.includes("gpu") || w.includes("system"); }) }
    Binding { target: SysStats; property: "homeDisk"; value: root.homes.some(s => { const w = Theme.scr(s.name, "widgets"); return w.includes("disk") || w.includes("system"); }) }
    Binding { target: SysStats; property: "detailed"; value: Sys.deckOpen }
    Binding { target: Media; property: "homeTracking"; value: root.homes.some(s => Theme.scr(s.name, "widgets").includes("player")) }
    Binding { target: Cava; property: "active"; value: root.homes.some(s => Theme.scr(s.name, "widgets").includes("cava")) }

    // история cpu переживает выгрузку окна; собираем только если виджет system есть на этом экране
    readonly property string widgetKey: (Theme.scr(root.screen?.name, "widgets") ?? []).join(",")
    readonly property bool hasSystem: (Theme.scr(root.screen?.name, "widgets") ?? []).includes("system")
    property var hist: [] // cpu за минуту: 34 столбца матрицы
    Connections {
        target: SysStats
        enabled: root.hasSystem && (root.homes.length > 0 || SysStats.cat)
        function onCpuChanged() { root.hist = root.hist.concat([SysStats.cpu]).slice(-34); }
    }

    LazyLoader {
        id: winLoader
        active: root.enabled && (!root.covered || unmapT.running)
        component: PanelWindow {
            id: win

            screen: root.screen
            anchors { left: true; right: true; top: true; bottom: true }
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            WlrLayershell.layer: WlrLayer.Bottom
            WlrLayershell.namespace: "glyph-home"

            SystemClock { id: clock; enabled: !root.covered; precision: SystemClock.Minutes }
            readonly property var en: Qt.locale("en_US")

            // мигающее двоеточие — два кадра в секунду, пауза в ultra/game/!motion
            property bool dim: false
            Timer {
                running: root.home && Theme.state.blink && Rules.moving
                interval: 500
                repeat: true
                onTriggered: win.dim = !win.dim
                onRunningChanged: if (!running) win.dim = false
            }

            readonly property var player: Media.player
            readonly property var buds: Bluetooth.devices.values.find(d => d.connected && d.batteryAvailable) ?? null

            function week(d) { // ISO-неделя
                const t = new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()));
                t.setUTCDate(t.getUTCDate() + 4 - (t.getUTCDay() || 7));
                return Math.ceil(((t - Date.UTC(t.getUTCFullYear(), 0, 1)) / 86400000 + 1) / 7);
            }
            readonly property string hello: { const h = clock.date.getHours(); return h < 5 ? "Good night" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"; }

            // мемоизируем раскладку бенто по widgetKey: правка обоев/настроек другого монитора не пересоздаёт виджеты
            property var bentoLayout: []
            function rebuildBento() {
                const out = [];
                let r = 0, c = 0;
                for (const id of Theme.scr(root.screen?.name, "widgets") ?? []) {
                    const w = Theme.kinds[id];
                    if (!w) continue;
                    if (c + w > 3) { r++; c = 0; }
                    if (r > 2) break;
                    out.push({ id, x: c * 240, y: 150 + r * 240 });
                    c += w;
                }
                bentoLayout = out;
            }
            Component.onCompleted: rebuildBento()
            Connections {
                target: root
                function onWidgetKeyChanged() { win.rebuildBento(); }
            }

            GlassWall {
                id: glassWall
                active: Theme.isGlass("widgets") && !root.covered
                screenName: root.screen?.name ?? ""
                screenW: stage.width
                screenH: stage.height
            }

            Stage {
                id: stage
                visible: !root.covered
                // раскладка под бар слева; бар сверху или снят с экрана — на его полширины влево, по центру
                x: Theme.state.barAt === "top" || !Theme.scr(root.screen?.name, "bar") ? -39 * Theme.s : 0

                Row {
                    x: 182
                    y: 150
                    Num { text: Theme.hh(clock.date); font.pixelSize: 300 }
                    Num { text: ":"; font.pixelSize: 300; opacity: Theme.state.blink && win.dim ? 0.2 : 1 }
                    Num { text: Qt.formatTime(clock.date, "mm"); font.pixelSize: 300 }
                }
                Lb {
                    x: 190
                    y: 448
                    text: `${win.en.toString(clock.date, "dddd · d MMMM")} · week ${win.week(clock.date)}`
                    px: 14
                }
                Text {
                    x: 188
                    y: 560
                    textFormat: Text.StyledText
                    text: `${win.hello},<br><font color="${Theme.grey}">${(Theme.state.name || Quickshell.env("USER")).replace(/&/g, "&amp;").replace(/</g, "&lt;")}.</font>`
                    font { family: Theme.ui; pixelSize: 54; weight: Font.Light; letterSpacing: -1 }
                    lineHeight: 1.1
                    color: Theme.fg
                }
                Row {
                    x: 190
                    y: 700
                    spacing: 28
                    Meta { icon: "\u{F009A}"; text: `${Notes.list.length} notifications` }
                    Meta { visible: Weather.ok; icon: Weather.glyph(Weather.now?.code ?? 0, Weather.now?.day); text: `${Math.round(Weather.now?.temp ?? 0)}° ${Weather.name(Weather.now?.code)}` }
                    Meta { visible: !!win.buds; icon: "\u{F02CB}"; text: `${win.buds?.name ?? ""} · ${Math.round((win.buds?.battery ?? 0) * 100)}%` }
                }

                // бенто: ячейки 220, зазор 20, сетка 3×3, правый край — в 80 от края экрана
                Repeater {
                    id: bento
                    model: win.bentoLayout
                    Loader {
                        required property var modelData
                        x: stage.width - 780 + modelData.x
                        y: modelData.y
                        sourceComponent: ({ weather: weatherW, calendar: calendarW, cpu: cpuW, ram: ramW, gpu: gpuW, disk: diskW,
                                            battery: batteryW, buds: budsW, player: playerW, system: systemW, github: githubW, cat: catW, cava: cavaW })[modelData.id] ?? null
                    }
                }

                // погода
                Component {
                    id: weatherW
                    W {
                        round: true
                        Column {
                            anchors.centerIn: parent
                            Icon {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: Weather.glyph(Weather.now?.code ?? 3, Weather.now?.day)
                                font.pixelSize: 78
                                layer.enabled: true
                                layer.effect: Dm { step: 4 }
                            }
                            Num { anchors.horizontalCenter: parent.horizontalCenter; topPadding: lead + 6; text: Weather.ok ? Math.round(Weather.now.temp) + "°" : "--"; font.pixelSize: 66 }
                            Lb {
                                anchors.horizontalCenter: parent.horizontalCenter
                                topPadding: 8
                                width: Math.min(implicitWidth, 160) // хорда круга на этой высоте
                                elide: Text.ElideRight
                                text: Weather.ok ? `${Weather.name(Weather.now.code)} · ${Math.round(Weather.days[0]?.min)}°/${Math.round(Weather.days[0]?.max)}°` : "no sky"
                            }
                        }
                    }
                }

                // календарь
                Component {
                    id: calendarW
                    W {
                        Column {
                            x: 24
                            y: 24
                            width: parent.width - 48
                            Lb { text: win.en.monthName(clock.date.getMonth()) }
                            Num { topPadding: lead + 8; text: clock.date.getDate(); font.pixelSize: 118 }
                            Row {
                                width: parent.width
                                topPadding: 14
                                Repeater {
                                    model: ["M", "T", "W", "T", "F", "S", "S"]
                                    Text {
                                        required property string modelData
                                        required property int index
                                        readonly property bool today: (clock.date.getDay() + 6) % 7 === index
                                        width: parent.width / 7
                                        horizontalAlignment: Text.AlignHCenter
                                        text: modelData
                                        font { family: Theme.mono; pixelSize: 11 }
                                        color: today ? Theme.fg : Theme.grey
                                        Rectangle { visible: parent.today; anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter } width: 10; height: 2; color: Theme.fg }
                                    }
                                }
                            }
                        }
                    }
                }

                // кольца: cpu, память, видеокарта, диск, батарея
                Component { id: cpuW; RingW { f: SysStats.cpu; value: Math.round(SysStats.cpu * 100); label: "cpu %" } }
                Component { id: ramW; RingW { f: SysStats.mem; value: Math.round(SysStats.mem * 100); label: "ram %" } }
                Component { id: gpuW; RingW { f: SysStats.gpu; value: Math.round(SysStats.gpu * 100); label: `gpu · ${Math.round(SysStats.gpuTemp)}°` } }
                Component { id: diskW; RingW { f: SysStats.disks[0]?.used ?? 0; value: Math.round((SysStats.disks[0]?.used ?? 0) * 100); label: "disk %" } }
                Component {
                    id: batteryW
                    RingW {
                        readonly property var bat: UPower.displayDevice
                        f: bat.percentage
                        value: Math.round(bat.percentage * 100)
                        label: bat.state === UPowerDeviceState.Charging ? "charging" : "battery"
                        on: bat.state !== UPowerDeviceState.Charging && bat.percentage < 0.15 ? Theme.red : Theme.fg
                    }
                }

                // плеер: обложка точками крутится 20 кадров/с, пока играет и дом на виду
                Component {
                    id: playerW
                    W {
                        span: 2
                        Item {
                            id: art
                            x: 28
                            anchors.verticalCenter: parent.verticalCenter
                            width: 164
                            height: 164
                            property real turn: 0
                            Timer { running: root.home && Media.playing && Rules.moving; interval: 50; repeat: true; onTriggered: art.turn = (art.turn + 360 / 14 / 20) % 360 }
                            Art { anchors.fill: parent; rotation: art.turn; url: win.player?.trackArtUrl ?? ""; step: 6 }
                        }
                        Column {
                            anchors { left: art.right; leftMargin: 26; right: parent.right; rightMargin: 28; verticalCenter: parent.verticalCenter }
                            Lb { text: `now playing · ${win.player?.identity ?? "silence"}`; width: parent.width; elide: Text.ElideRight }
                            Text {
                                width: parent.width
                                topPadding: 10
                                maximumLineCount: 1
                                elide: Text.ElideRight
                                text: Media.title || "Nothing on"
                                textFormat: Text.PlainText
                                font { family: Theme.ui; pixelSize: 26; weight: Font.DemiBold }
                                color: Theme.fg
                            }
                            Text {
                                width: parent.width
                                maximumLineCount: 1
                                elide: Text.ElideRight
                                text: Media.artist
                                textFormat: Text.PlainText
                                font { family: Theme.ui; pixelSize: 15 }
                                color: Theme.grey
                            }
                            Item { width: 1; height: 18 }
                            Seg { width: parent.width; height: 6; n: 24; f: win.player?.lengthSupported && win.player.length > 0 ? Media.position / win.player.length : 0 } // firefox длину не шлёт
                            Item { width: 1; height: 16 }
                            Controls { size: 22; play: 52 }
                        }
                    }
                }

                // наушники кольцом; нет их — громкость
                Component {
                    id: budsW
                    W {
                        round: true
                        Notch { onNotch: d => Sys.setVol(Sys.vol + d * 0.05) }
                        Ring { anchors { fill: parent; margins: 12 } f: win.buds ? win.buds.battery : Sys.vol }
                        Column {
                            anchors.centerIn: parent
                            Icon { anchors.horizontalCenter: parent.horizontalCenter; text: win.buds ? "\u{F02CB}" : "\u{F057E}"; font.pixelSize: 30 }
                            Num { anchors.horizontalCenter: parent.horizontalCenter; topPadding: lead + 8; text: Math.round((win.buds ? win.buds.battery : Sys.vol) * 100); font.pixelSize: 54 }
                            Lb {
                                anchors.horizontalCenter: parent.horizontalCenter
                                topPadding: 6
                                width: 130
                                horizontalAlignment: Text.AlignHCenter
                                elide: Text.ElideRight
                                text: win.buds?.name ?? "volume"
                            }
                        }
                    }
                }

                // кот: гифка матрицей в тон темы; танцует, только пока дом виден
                Component {
                    id: catW
                    W {
                        id: cw
                        Gif { anchors.fill: parent; playing: root.home; bg: Theme.isGlass("widgets") ? Theme.fade(Theme.s1, 0) : cw.color }
                    }
                }

                // cava матрицей в круге: 15 колонок, только 177 точек внутри круга и 15 биндингов на Cava.bars вместо 225
                Component {
                    id: cavaW
                    W {
                        round: true
                        Row {
                            anchors.centerIn: parent
                            spacing: 4
                            Repeater {
                                model: 15
                                Column {
                                    id: ccol
                                    required property int index
                                    readonly property int cx: index - 7
                                    readonly property int half: Math.floor(Math.sqrt(7.5 * 7.5 - cx * cx))
                                    readonly property real lit: (Cava.bars[Math.abs(cx)] ?? 0) * (half + 1)
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 4
                                    Repeater {
                                        model: 2 * ccol.half + 1
                                        Rectangle {
                                            required property int index
                                            readonly property int cy: Math.abs(index - ccol.half)
                                            width: 8
                                            height: 8
                                            radius: 4
                                            color: cy < ccol.lit ? Theme.fg : Theme.s3
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // система: цифры и график cpu матрицей — 34 колонки (34 расчёта h вместо 272 и кэшированный offColor)
                Component {
                    id: systemW
                    W {
                        span: 3
                        Grid {
                            x: 34
                            anchors.verticalCenter: parent.verticalCenter
                            columns: 2
                            columnSpacing: 10
                            rowSpacing: 22
                            Stat { label: "cpu"; value: Math.round(SysStats.cpu * 100) + "%" }
                            Stat { label: "mem"; value: SysStats.memUsed.toFixed(1) + "G" }
                            Stat { label: "gpu"; value: Math.round(SysStats.gpuTemp) + "°" }
                            Stat { label: "disk"; value: Math.round((SysStats.disks[0]?.used ?? 0) * 100) + "%" }
                        }
                        Column {
                            x: 344
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - x - 34
                            spacing: 12
                            Lb { text: "cpu · 60 s" }
                            Row {
                                id: spark
                                width: parent.width
                                spacing: 4
                                readonly property real d: (width - 33 * spacing) / 34
                                readonly property color offColor: Theme.isGlass("widgets") ? Theme.fade(Theme.fg, 0.14) : Theme.s2
                                Repeater {
                                    model: 34
                                    Column {
                                        id: scol
                                        required property int index
                                        readonly property int h: Math.round(1 + 6 * (root.hist[index - 34 + root.hist.length] ?? 0))
                                        spacing: 4
                                        Repeater {
                                            model: 8
                                            Rectangle {
                                                required property int index
                                                readonly property int up: 8 - index // 8 сверху … 1 снизу
                                                width: spark.d
                                                height: spark.d
                                                radius: spark.d / 2
                                                color: up === scol.h ? Theme.fg : up < scol.h ? Theme.grey : spark.offColor
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // github: two cells, 26 weeks by default so the cells stay readable; click the grid to
            // switch to the full year. Public + private when the profile setting exposes them.
            Component {
                id: githubW
                W {
                    id: gw
                    span: 2
                    property var hover: null
                    property bool full: false
                    readonly property var shownWeeks: GitHub.weeks.slice(full ? -53 : -26)
                    readonly property int shownTotal: {
                        let n = 0;
                        for (let w = 0; w < shownWeeks.length; w++) {
                            const days = shownWeeks[w];
                            for (let d = 0; d < days.length; d++) n += days[d].count;
                        }
                        return n;
                    }

                    Item {
                        anchors { fill: parent; margins: 10 }

                        Column {
                            anchors.centerIn: parent
                            width: parent.width
                            visible: GitHub.ready
                            spacing: 8

                            Item {
                                width: parent.width
                                height: 46
                                Row {
                                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                                    spacing: 8
                                    Icon { anchors.verticalCenter: parent.verticalCenter; text: "\u{F09B}"; font.pixelSize: 20 }
                                    Lb { anchors.verticalCenter: parent.verticalCenter; text: GitHub.login || "github"; px: 12 }
                                }
                                Column {
                                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                    Num { anchors.horizontalCenter: parent.horizontalCenter; text: gw.shownTotal; font.pixelSize: 30 }
                                    Lb { anchors.horizontalCenter: parent.horizontalCenter; text: gw.full ? "1 year" : "6 months"; px: 9 }
                                }
                            }

                            Item {
                                width: parent.width
                                height: grid.height

                                Grid {
                                    id: grid
                                    width: parent.width
                                    height: 7 * cell + 6 * spacing
                                    columns: gw.shownWeeks.length
                                    spacing: 2
                                    readonly property real cell: (width - (columns - 1) * spacing) / columns

                                    Repeater {
                                        model: gw.shownWeeks.length * 7
                                        Rectangle {
                                            required property int index
                                            readonly property int col: index % gw.shownWeeks.length
                                            readonly property int row: Math.floor(index / gw.shownWeeks.length)
                                            readonly property var day: gw.shownWeeks[col]?.[row] ?? null
                                            width: grid.cell
                                            height: grid.cell
                                            radius: Math.min(3, grid.cell * 0.25)
                                            color: !day || day.future ? "transparent" : [Theme.s2, Theme.s3, Theme.mute, Theme.grey, Theme.fg][day.level]
                                            border.width: day && !day.future && day.date === GitHub.today ? 1 : 0
                                            border.color: Theme.accent
                                        }
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: gw.full = !gw.full
                                    onPositionChanged: {
                                        const p = grid.cell + grid.spacing;
                                        const c = Math.floor(mouse.x / p), r = Math.floor(mouse.y / p);
                                        const d = gw.shownWeeks[c]?.[r];
                                        gw.hover = c >= 0 && c < gw.shownWeeks.length && r >= 0 && r < 7 && d && !d.future ? d : null;
                                    }
                                    onExited: gw.hover = null
                                }
                            }

                            Item {
                                width: parent.width
                                height: 14
                                TapHandler { onTapped: gw.full = !gw.full }
                                Lb {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: `today ${GitHub.todayCount} · streak ${GitHub.streak}`
                                    px: 9
                                }
                                Lb {
                                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                    px: 9
                                    color: gw.hover ? Theme.fg : Theme.grey
                                    text: gw.hover
                                        ? `${win.en.toString(new Date(gw.hover.date + "T12:00:00Z"), "d MMM")} · ${gw.hover.count}`
                                        : gw.full ? "click · 6 months" : "click · 1 year"
                                }
                            }
                        }

                        Lb {
                            anchors.centerIn: parent
                            visible: !GitHub.ready
                            text: `github · ${GitHub.note || "loading"}`
                        }
                    }
                }
            }

            component W: Rectangle {
                id: wbox
                property int span: 1
                property bool round
                width: span * 220 + (span - 1) * 20
                height: 220
                radius: round ? 110 : Theme.corner(40)
                color: glassWall.ready ? "transparent" : Theme.surf("widgets", false)
                border { width: glassWall.ready ? 0 : 1; color: Theme.rim("widgets") }
                Glass {
                    wall: glassWall
                    part: "widgets"
                    rad: wbox.radius
                    rx: (wbox.parent?.x ?? 0) + stage.x / Theme.s
                    ry: wbox.parent?.y ?? 0
                    sw: stage.width
                    sh: stage.height
                }
            }
            // круглый виджет: кольцо из точек горит долей f, в центре число и подпись
            component RingW: Rectangle {
                id: rw
                property real f
                property string value
                property string label
                property color on: Theme.fg
                width: 220
                height: 220
                radius: 110
                color: glassWall.ready ? "transparent" : Theme.surf("widgets", false)
                border { width: glassWall.ready ? 0 : 1; color: Theme.rim("widgets") }
                Glass {
                    wall: glassWall
                    part: "widgets"
                    rad: rw.radius
                    rx: (rw.parent?.x ?? 0) + stage.x / Theme.s
                    ry: rw.parent?.y ?? 0
                    sw: stage.width
                    sh: stage.height
                }
                Ring { anchors { fill: parent; margins: 12 } f: rw.f; on: rw.on }
                Column {
                    anchors.centerIn: parent
                    Num { anchors.horizontalCenter: parent.horizontalCenter; text: rw.value; font.pixelSize: 72 }
                    Lb { anchors.horizontalCenter: parent.horizontalCenter; topPadding: 8; text: rw.label }
                }
            }
            component Meta: Row {
                property string icon
                property string text
                spacing: 10
                Icon { anchors.verticalCenter: parent.verticalCenter; text: parent.icon; font.pixelSize: 16 }
                Lb { anchors.verticalCenter: parent.verticalCenter; text: parent.text }
            }
            component Stat: Column {
                property string label
                property string value
                width: 130
                Lb { text: parent.label }
                Num { topPadding: lead + 6; text: parent.value }
            }
        }
    }
}
