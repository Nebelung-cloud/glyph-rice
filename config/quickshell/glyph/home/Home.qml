import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Hyprland
import Quickshell.Services.UPower
import Quickshell.Wayland
import qs
import qs.components
import qs.services

// «домашний экран» на слое bottom, прозрачный: часы Doto, приветствие и бенто виджетов. Сетка, шар и обои — под ним, в Back.
// Окно открылось — всё уходит под него само. Опрос системы и анимации — только пока воркспейс пуст
PanelWindow {
    id: root

    anchors { left: true; right: true; top: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "glyph-home"

    // дом виден, когда пуст воркспейс своего экрана, а не того, где фокус: работаешь на втором — дом первого живой
    function idle(s) { return (Hyprland.monitorFor(s)?.activeWorkspace?.toplevels.values.length ?? 0) === 0; }
    readonly property bool home: visible && idle(screen)
    // под тайловым/полноэкранным окном Stage прячем (чтобы SysStats.cpu от RunCat не перерисовывал 2880×1800 зря),
    // а под плавающими диалогами (pavucontrol, Rice, PiP) дом остаётся видимым позади
    readonly property bool covered: Hyprland.monitorFor(screen)?.activeWorkspace?.toplevels.values.some(t => !(t.lastIpcObject?.floating ?? false)) ?? false
    // значения — общие для всех домов (по экранам, где дом есть и виден): иначе Binding'и соседних домов перетирали бы друг
    // друга. Не в делегате: уничтоженный Binding значение не возвращает — убрал виджет, а cava работала бы вечно.
    // ponytail: cava — если стоит в списке, даже не влезшей в 3 × 3
    readonly property var homes: Quickshell.screens.filter(s => Theme.scr(s.name, "home") && idle(s))
    Binding { target: SysStats; property: "detailed"; value: root.homes.length > 0 || Sys.deckOpen }
    Binding { target: Cava; property: "active"; value: root.homes.some(s => Theme.scr(s.name, "widgets").includes("cava")) }

    SystemClock { id: clock; precision: SystemClock.Minutes }
    readonly property var en: Qt.locale("en_US")

    // мигающее двоеточие — два кадра в секунду, а не анимация на каждый vsync
    property bool dim: false
    Timer { running: root.home && Theme.state.blink; interval: 500; repeat: true; onTriggered: root.dim = !root.dim }

    readonly property var player: Media.player
    readonly property var buds: Bluetooth.devices.values.find(d => d.connected && d.batteryAvailable) ?? null
    property var hist: [] // cpu за минуту: 34 столбца матрицы
    Connections {
        target: SysStats
        function onCpuChanged() { root.hist = root.hist.concat([SysStats.cpu]).slice(-34); }
    }

    function week(d) { // ISO-неделя
        const t = new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()));
        t.setUTCDate(t.getUTCDate() + 4 - (t.getUTCDay() || 7));
        return Math.ceil(((t - Date.UTC(t.getUTCFullYear(), 0, 1)) / 86400000 + 1) / 7);
    }
    readonly property string hello: { const h = clock.date.getHours(); return h < 5 ? "Good night" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"; }

    GlassWall {
        id: glassWall
        active: Theme.isGlass("widgets") && root.visible
        screenName: root.screen?.name ?? ""
        screenW: stage.width
        screenH: stage.height
    }

    // подсветка сетки под курсором: только над пустым фоном (не над виджетами), только без обоев.
    // Шейдер — не на весь экран, а квадратом вокруг курсора: дом перерисовывается часто, полноэкранный проход был бы дорог
    HoverHandler { id: hover }
    readonly property bool bare: Theme.state.grid && !root.covered && Theme.wallSrc(Theme.scr(root.screen?.name, "wall")) === ""
    readonly property bool overBg: {
        if (!hover.hovered) return false;
        const p = stage.mapFromItem(null, hover.point.position.x, hover.point.position.y);
        return stage.childAt(p.x, p.y) === null;
    }
    ShaderEffect {
        id: glow
        readonly property real box: 2 * 230 * Theme.s
        width: box; height: box
        x: Math.round(mouse.x - box / 2)
        y: Math.round(mouse.y - box / 2)
        visible: root.bare && strength > 0.001
        fragmentShader: Qt.resolvedUrl("../components/shaders/hover.frag.qsb")
        readonly property size size: Qt.size(width, height)
        readonly property point origin: Qt.point(x, y) // где квадрат на экране — чтобы сетка совпадала с Back
        property point mouse: hover.point.position
        Behavior on mouse { enabled: glow.strength > 0.01; PropertyAnimation { duration: 180; easing.type: Easing.OutCubic } }
        readonly property real pitch: 32 * Theme.s
        readonly property real dotR: 1.5 * Theme.s
        property real radius: (root.overBg ? 220 : 120) * Theme.s
        Behavior on radius { NumberAnimation { duration: 700; easing.type: Easing.OutCubic } }
        property real strength: root.overBg && root.bare ? 1 : 0
        Behavior on strength { NumberAnimation { duration: 600; easing.type: Easing.InOutSine } }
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
            Num { text: ":"; font.pixelSize: 300; opacity: Theme.state.blink && root.dim ? 0.2 : 1 }
            Num { text: Qt.formatTime(clock.date, "mm"); font.pixelSize: 300 }
        }
        Lb {
            x: 190
            y: 448
            text: `${root.en.toString(clock.date, "dddd · d MMMM")} · week ${root.week(clock.date)}`
            px: 14
        }
        Text {
            x: 188
            y: 560
            textFormat: Text.StyledText
            text: `${root.hello},<br><font color="${Theme.grey}">${(Theme.state.name || Quickshell.env("USER")).replace(/&/g, "&amp;").replace(/</g, "&lt;")}.</font>`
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
            Meta { visible: !!root.buds; icon: "\u{F02CB}"; text: `${root.buds?.name ?? ""} · ${Math.round((root.buds?.battery ?? 0) * 100)}%` }
        }

        // бенто: ячейки 220, зазор 20, сетка 3×3, правый край — в 80 от края экрана (на 1920 — с 1140, на широком — правее).
        // Какие виджеты и в каком порядке — Theme.state.widgets (настройки; у экрана могут быть свои), ширины — Theme.kinds.
        // Кладём слева направо: не влез в ряд — со следующего, в три ряда не влез — не показывается.
        // Квадрат со скруглением 40 или круг — других форм нет
        Repeater {
            id: bento
            model: {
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
                return out;
            }
            Loader {
                required property var modelData
                x: stage.width - 780 + modelData.x
                y: modelData.y
                sourceComponent: ({ weather: weatherW, calendar: calendarW, cpu: cpuW, ram: ramW, gpu: gpuW, disk: diskW,
                                    battery: batteryW, buds: budsW, player: playerW, system: systemW, cat: catW, cava: cavaW })[modelData.id] ?? null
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
                    Lb { text: root.en.monthName(clock.date.getMonth()) }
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

        // плеер: обложка точками крутится, пока играет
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
                    Timer { running: root.home && Media.playing; interval: 33; repeat: true; onTriggered: art.turn = (art.turn + 360 / 14 / 30) % 360 }
                    Art { anchors.fill: parent; rotation: art.turn; url: root.player?.trackArtUrl ?? ""; step: 6 }
                }
                Column {
                    anchors { left: art.right; leftMargin: 26; right: parent.right; rightMargin: 28; verticalCenter: parent.verticalCenter }
                    Lb { text: `now playing · ${root.player?.identity ?? "silence"}`; width: parent.width; elide: Text.ElideRight }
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
                    Seg { width: parent.width; height: 6; n: 24; f: root.player?.lengthSupported && root.player.length > 0 ? Media.position / root.player.length : 0 } // firefox длину не шлёт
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
                Notch { onNotch: d => Sys.setVol(Sys.vol + d * 0.05) } // колесо — громкость, и при наушниках: их заряд колесом не крутят
                Ring { anchors { fill: parent; margins: 12 } f: root.buds ? root.buds.battery : Sys.vol }
                Column {
                    anchors.centerIn: parent
                    Icon { anchors.horizontalCenter: parent.horizontalCenter; text: root.buds ? "\u{F02CB}" : "\u{F057E}"; font.pixelSize: 30 }
                    Num { anchors.horizontalCenter: parent.horizontalCenter; topPadding: lead + 8; text: Math.round((root.buds ? root.buds.battery : Sys.vol) * 100); font.pixelSize: 54 }
                    Lb {
                        anchors.horizontalCenter: parent.horizontalCenter
                        topPadding: 6
                        width: 130
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        text: root.buds?.name ?? "volume"
                    }
                }
            }
        }

        // кот: гифка матрицей в тон темы через шейдер обоев (как Wall в look 0), какая — services/Gifs, сама плитка — Gif.
        // Танцует, только пока дом виден
        Component {
            id: catW
            W {
                id: cw
                Gif { anchors.fill: parent; playing: root.home; bg: Theme.isGlass("widgets") ? Theme.fade(Theme.s1, 0) : cw.color }
            }
        }

        // cava матрицей в круге, как Glyph Matrix на спинке Nothing Phone (3): бас в центре, к краям верхи, столбики растут
        // от середины вверх и вниз. Тишина — погасшие точки. cava работает, только пока дом виден
        Component {
            id: cavaW
            W {
                round: true
                Grid {
                    anchors.centerIn: parent
                    columns: 15
                    spacing: 4
                    Repeater {
                        model: 15 * 15
                        Rectangle {
                            required property int index
                            readonly property int cx: index % 15 - 7
                            readonly property int cy: Math.floor(index / 15) - 7
                            readonly property int half: Math.floor(Math.sqrt(7.5 * 7.5 - cx * cx)) // полвысоты столбца внутри круга
                            readonly property real v: Cava.bars[Math.abs(cx)] ?? 0
                            width: 8
                            height: 8
                            radius: 4
                            // вне круга — прозрачная, не visible: Grid сдвинул бы остальные
                            color: Math.abs(cy) > half ? "transparent" : Math.abs(cy) < v * (half + 1) ? Theme.fg : Theme.s3
                        }
                    }
                }
            }
        }

        // система: цифры и график cpu матрицей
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
                    // верхняя точка столбца белая, под ней серые
                    Grid {
                        id: spark
                        width: parent.width
                        columns: 34
                        spacing: 4
                        readonly property real d: (width - 33 * spacing) / 34
                        Repeater {
                            model: 34 * 8
                            Rectangle {
                                required property int index
                                readonly property int x_: index % 34
                                readonly property int up: 8 - Math.floor(index / 34) // 8 сверху … 1 снизу
                                readonly property int h: Math.round(1 + 6 * (root.hist[x_ - 34 + root.hist.length] ?? 0))
                                width: spark.d
                                height: spark.d
                                radius: spark.d / 2
                                color: up === h ? Theme.fg : up < h ? Theme.grey : Theme.isGlass("widgets") ? Theme.fade(Theme.fg, 0.14) : Theme.s2
                            }
                        }
                    }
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
