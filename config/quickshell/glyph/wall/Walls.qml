import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs
import qs.components
import "../prefs"

// обои: Super+Shift+W или настройки → look. Не сетка картинок — экран целиком и есть превью: выбранная собирается точками
// волной от ленты внизу. Лента — круги-миниатюры точками, выбранная по центру в кольце (оно горит долей пути по коллекции),
// под живой сейчас — красная точка. Первый круг — NOTHING: без картинки, только сетка и шар.
// ←→ / колесо — листать, tab — вид (точки / цветные точки / серое фото / цвет), ↑↓ — шаг точек, shift ↑↓ — яркость, ↵ или клик по
// выбранной — поставить, esc — как было. Картинки — из Theme.state.wallDir, копии под экран — в Theme.wallCache (один раз)
PanelWindow {
    id: root

    readonly property string dir: Theme.state.wallDir || Quickshell.env("HOME") + "/Pictures/Wallpapers"
    readonly property var looks: ["dots", "vivid", "mono", "color"]
    readonly property var order: [0, 3, 1, 2] // wallLook по местам в пилюле: vivid пришёл позже, старые номера в glyph.json те же
    // копии — по максимальному физическому экрану (переносимо на мультимонитор и без laptop-дефолта)
    readonly property string res: {
        let mw = 0, mh = 0;
        for (const s of Quickshell.screens) {
            const dpr = s.devicePixelRatio || 1;
            mw = Math.max(mw, Math.round(s.width * dpr));
            mh = Math.max(mh, Math.round(s.height * dpr));
        }
        return mw && mh ? `${mw}x${mh}^` : "1920x1080^";
    }

    property var files: [] // оригиналы, у которых уже есть копия, по имени
    property var fresh: [] // что нашёл текущий проход
    property bool _batchDone: false
    readonly property var list: [""].concat(files)
    // выбранное — путём, номер — от него: пока кэш дописывается, новые встают в середину и лента не съезжает
    property string pick: ""
    readonly property int sel: Math.max(0, list.indexOf(pick))
    property int look: 0
    property int pitch: 10
    property int bright: 85

    function name(p) { return p ? p.slice(p.lastIndexOf("/") + 1).replace(/\.[^.]+$/, "") : "nothing"; }
    function go(d) { pick = list[Math.max(0, Math.min(list.length - 1, sel + d))]; }

    // превью — когда перестали листать: каждая картинка — декод и 20 МБ в видеопамять, на быстрой прокрутке это рывки.
    // Лента едет сразу
    property string view: ""
    onPickChanged: settle.restart()
    Timer { id: settle; interval: 160; onTriggered: root.view = root.pick }

    // лента едет одной анимацией: pos догоняет sel, круги считают место от дробного расстояния до него
    property real pos: sel
    Behavior on pos { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
    // круг на расстоянии d: выбранный 190, соседи 128, дальше на 12 меньше, не меньше 64; между целыми — по прямой
    function size(d) { d = Math.abs(d); return d < 1 ? 190 - 62 * d : Math.max(64, 128 - (d - 1) * 12); }
    // центры кругов на целых d, дальше 9 не нужно — там уже не видно
    readonly property var at: {
        const a = [0];
        for (let k = 1; k <= 10; k++) a.push(a[k - 1] + (size(k - 1) + size(k)) / 2 + (k === 1 ? 44 : 22));
        return a;
    }
    function off(d) {
        const a = Math.min(Math.abs(d), 9), k = Math.floor(a), x = at[k] + (at[k + 1] - at[k]) * (a - k);
        return d < 0 ? -x : x;
    }

    property bool shown: false
    property real t: shown ? 1 : 0
    Behavior on t { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
    Binding { target: Sys; property: "wallOpen"; value: root.visible }

    // экранов несколько — обои на все (общие; свои у экранов снимаются) или только на этот, где открыт пикер
    property string mon: ""
    property bool own: false
    function open() {
        const s = Theme.state;
        mon = Hyprland.focusedMonitor?.name ?? "";
        // "" — своё «без обоев». Экран один (второй отключили) — переключателя нет, обои общие, и своё «all» снимет
        own = Quickshell.screens.length > 1 && Theme.own(mon)?.wall !== undefined;
        pick = Theme.scr(mon, "wall");
        settle.stop();
        view = pick;
        look = s.wallLook;
        pitch = s.wallPitch;
        bright = s.wallBright;
        if (!scan.running) {
            fresh = [];
            _batchDone = false;
            scan.running = true;
        }
        shown = true;
        stage.forceActiveFocus();
    }
    function close() { shown = false; }
    function toggle() { shown ? close() : open(); }
    function apply() {
        const s = Theme.state;
        if (own) Theme.setScr(mon, "wall", pick);
        else {
            s.wall = pick;
            for (const n in s.screens) if (s.screens[n].wall !== undefined) Theme.setScr(n, "wall", undefined);
        }
        s.wallLook = look;
        s.wallPitch = pitch;
        s.wallBright = bright;
        close();
    }

    function flushFiles() {
        const f = root.fresh.slice().sort();
        if (f.join("\n") !== root.files.join("\n")) root.files = f;
        if (root.view && f.includes(root.view) && prev.item?.cur?.status === Image.Error) {
            prev.item.shown = "";
            prev.item.change();
        }
    }
    Timer { id: filesFlush; interval: 150; onTriggered: root.flushFiles() }

    // копии под экран. Свежие проверяет один bash и отдаёт пачкой до разделителя "---" (один апдейт вместо O(N²));
    // дальше magick дописывает отсутствующие по три в параллель с троттлингом обновления ленты
    Process {
        id: scan
        command: ["bash", "-c", `shopt -s nullglob nocaseglob; mkdir -p "$2"; todo=()
for f in "$1"/*.{jpg,jpeg,png,webp}; do
    if [ "$2/\${f##*/}.jpg" -nt "$f" ]; then printf '%s\\n' "$f"; else todo+=("$f"); fi
done
printf '%s\\n' '---'
[ \${#todo[@]} -eq 0 ] || command -v magick >/dev/null || exit 0
[ \${#todo[@]} -eq 0 ] || printf '%s\\0' "\${todo[@]}" | xargs -0 -P 3 -I{} sh -c 'b=$(basename "$1")
magick "\${1##*.}:$1[0]" -resize "$3" -quality 90 "$2/.$b.jpg" 2>/dev/null && mv "$2/.$b.jpg" "$2/$b.jpg" && printf "%s\\n" "$1"' _ {} "$2" "$3"`,
            "bash", root.dir, Theme.wallCache, root.res]
        stdout: SplitParser {
            onRead: f => {
                if (f === "---") {
                    root._batchDone = true;
                    root.flushFiles();
                    return;
                }
                root.fresh.push(f);
                if (root._batchDone) filesFlush.restart();
            }
        }
        onExited: {
            filesFlush.stop();
            root.flushFiles();
        }
    }

    visible: t > 0
    anchors { left: true; right: true; top: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "glyph-wall"

    Stage {
        id: stage
        opacity: root.t
        focus: true
        Keys.onPressed: e => {
            const up = e.key === Qt.Key_Up, down = e.key === Qt.Key_Down;
            if (e.key === Qt.Key_Left || e.key === Qt.Key_H) root.go(-1);
            else if (e.key === Qt.Key_Right || e.key === Qt.Key_L) root.go(1);
            else if (e.key === Qt.Key_Home) root.pick = "";
            else if (e.key === Qt.Key_Tab) root.look = root.order[(root.order.indexOf(root.look) + 1) % 4];
            else if (e.key === Qt.Key_Backtab) root.look = root.order[(root.order.indexOf(root.look) + 3) % 4];
            else if ((up || down) && e.modifiers & Qt.ShiftModifier) root.bright = Math.max(10, Math.min(100, root.bright + (up ? 5 : -5)));
            else if (up || down) root.pitch = Math.max(4, Math.min(32, root.pitch + (up ? 1 : -1)));
            else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) root.apply();
            else if (e.key === Qt.Key_Escape) root.close();
            else return;
            e.accepted = true;
        }

        // то же, что под обоями дома: сетка и шар — их видно у NOTHING и в волне к нему; картинка закрыла — не рисуем
        Rectangle { anchors.fill: parent; color: Theme.bg }
        Image {
            visible: root.visible && Theme.state.grid && !prev.item?.opaque
            anchors.fill: parent
            fillMode: Image.Tile
            source: visible ? "data:image/svg+xml," + encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><circle cx="16" cy="16" r="1.5" fill="#${Theme.hex(Theme.s2)}"/></svg>`) : ""
        }
        Orb { visible: root.visible && Theme.state.orb && !prev.item?.opaque; x: stage.width - 720; y: stage.height - 580 }
        // превью живёт, пока пикер виден: закрыли — две картинки под экран выгружены
        Loader {
            id: prev
            anchors.fill: parent
            active: root.visible
            sourceComponent: Wall {
                path: root.view ? Theme.wallSrc(root.view) : ""
                look: root.look
                pitch: root.pitch
                bright: root.bright / 100
                origin: Qt.point(width / 2, 850)
            }
        }

        // колесо — листать; клик мимо — снять фокус с ручек
        MouseArea {
            anchors.fill: parent
            property real acc: 0
            onClicked: stage.forceActiveFocus()
            onWheel: w => {
                acc += w.angleDelta.y || w.angleDelta.x;
                while (Math.abs(acc) >= 120) {
                    root.go(acc > 0 ? -1 : 1);
                    acc -= Math.sign(acc) * 120;
                }
            }
        }

        // поверх картинки метки должны читаться: сверху и снизу фон сходит на нет
        Rectangle {
            width: parent.width
            height: 380
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.fade(Theme.bg, 0.85) }
                GradientStop { position: 1; color: Theme.fade(Theme.bg, 0) }
            }
        }
        Rectangle {
            y: parent.height - height
            width: parent.width
            height: 460
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.fade(Theme.bg, 0) }
                GradientStop { position: 1; color: Theme.fade(Theme.bg, 0.9) }
            }
        }

        // номер Doto и имя
        Column {
            x: 150 - 30 * (1 - root.t)
            y: 110
            Lb { text: `wallpaper · ${root.files.length} in ${root.dir.replace(Quickshell.env("HOME"), "~")}` }
            Row {
                topPadding: 18
                spacing: 10
                Num { id: idx; text: String(root.sel).padStart(2, "0"); font.pixelSize: 150 }
                Num { anchors.baseline: idx.baseline; text: "/" + String(root.list.length - 1).padStart(2, "0"); font.pixelSize: 54; color: Theme.mute }
            }
            Lb { topPadding: 22; width: 700; elide: Text.ElideRight; text: root.name(root.pick); px: 14; color: Theme.fg }
        }

        // вид и ручки
        Column {
            anchors { right: parent.right; rightMargin: 150 - 30 * (1 - root.t) }
            y: 110
            spacing: 30
            Pick { visible: Quickshell.screens.length > 1; anchors.right: parent.right; label: "for"; opts: ["all", root.mon.toLowerCase()]; cur: root.own ? 1 : 0; onPicked: i => root.own = i === 1 }
            Pick { label: "look"; opts: root.looks; cur: root.order.indexOf(root.look); onPicked: i => root.look = root.order[i] }
            Row {
                anchors.right: parent.right
                spacing: 36
                Dial { size: 120; label: "dot · px"; from: 4; to: 32; live: true; value: root.pitch; onMoved: v => root.pitch = v }
                Dial { size: 120; label: "light · %"; from: 10; to: 100; step: 5; live: true; value: root.bright; onMoved: v => root.bright = v }
            }
        }

        // лента. Выбранная всегда в центре — кольцо стоит, круги едут под ним. Круги одного размера 190 и сжаты scale:
        // слой с точками (Art) отрисован один раз, а меняй width — перерисовывался бы на каждом кадре у всех пятнадцати
        Ring {
            x: stage.width / 2 - width / 2
            y: 850 - height / 2
            width: root.size(0) + 36
            height: width
            n: 60
            dot: 4
            f: root.list.length > 1 ? root.sel / (root.list.length - 1) : 0
        }
        // кольцевой пул из 15 слотов по модулю 15: при шаге ±1 обновляется только 1 крайний слот, остальные 14 не перезагружаются
        Repeater {
            model: 15
            Item {
                id: th
                required property int index
                readonly property int itemIndex: {
                    const base = Math.round(root.pos) - 7;
                    return base + ((index - base) % 15 + 15) % 15;
                }
                readonly property bool valid: itemIndex >= 0 && itemIndex < root.list.length
                readonly property string itemPath: valid ? root.list[itemIndex] : ""
                readonly property real d: itemIndex - root.pos
                visible: valid && Math.abs(d) < 7.5
                x: stage.width / 2 + root.off(d) - 95
                y: 850 - 95
                width: 190
                height: 190
                scale: root.size(d) / 190
                opacity: 1 - Math.abs(d) * 0.12

                Loader {
                    anchors.fill: parent
                    active: root.visible && th.visible && !!th.itemPath
                    sourceComponent: Art {
                        url: Theme.url(Theme.wallSrc(th.itemPath))
                        step: 6
                        cache: true
                        thumbSize: Qt.size(190, 190)
                    }
                }
                Rectangle {
                    visible: th.valid && !th.itemPath
                    anchors.fill: parent
                    radius: width / 2
                    color: Theme.bg
                    border { width: 1; color: Theme.s3 }
                    Lb { anchors.centerIn: parent; text: "nothing" }
                }
                // живые сейчас
                Rectangle {
                    visible: th.valid && th.itemPath === Theme.scr(root.mon, "wall")
                    anchors { horizontalCenter: parent.horizontalCenter; top: parent.bottom; topMargin: th.itemIndex === root.sel ? 36 : 22 }
                    width: 10
                    height: 10
                    radius: 5
                    color: Theme.accent
                }
                TapHandler {
                    enabled: th.valid
                    onTapped: {
                        if (th.itemIndex === root.sel) root.apply();
                        else root.pick = th.itemPath;
                    }
                }
                HoverHandler { cursorShape: Qt.PointingHandCursor }
            }
        }

        Row {
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 56 }
            spacing: 34
            Lb { text: "←→ browse" }
            Lb { text: "tab look" }
            Lb { text: "↑↓ dot size" }
            Lb { text: "shift ↑↓ light" }
            Lb { text: "↵ set" }
            Lb { text: "esc back"; TapHandler { onTapped: root.close() } }
        }
    }
}
