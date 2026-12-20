import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.UPower
import Quickshell.Wayland
import qs
import qs.components
import qs.services
import qs.settings
import "../bento.js" as Bento

// настройки glyph: Super+I. Не форма, а предметы. Слева столбец слов Doto, как в меню питания, — выбранное крупно, с красной
// точкой. Справа раздел вживую: дом — макет бенто 3 × 3, deck — экран с панелью у края, окна — рабочий стол с зазорами,
// простой — шкала минут, по которой гаснет экран. Числа — кольца точек (тянуть по кругу, колесо), тумблеры — пилюли,
// где выезжает белое. ↑↓ — разделы, Tab — по предметам, ←→ — менять, ввод текста — поиск, esc — закрыть.
// Всё сразу в деле: Theme.state (glyph.json) и Rules.store (rules.json, общий с demonshot) + нужный apply.
// Зазоры/рамка/blur/тени — через Theme.apply: Rules.windows() вернул бы окнам вид demonshot
PanelWindow {
    id: root

    property int sel: 0
    signal wallRequested // обои — свой экран (wall/Walls), его открывает shell.qml
    readonly property var sections: ["HOME", "DECK", "BAR", "LOOK", "STYLE", "WINDOWS", "DISPLAY", "AUDIO", "POWER", "INPUT", "REGION", "APPS", "NOTIFICATIONS", "IDLE", "GITHUB", "SHELL"]
    readonly property string moves: "shift ←→ move · ↵ swap · del drop · drag"
    readonly property string homeMoves: "drag to place or remove · shift arrows · ↵ swap · del"
    readonly property string rings: "drag round the rings · scroll"
    readonly property var hints: [homeMoves, moves, moves, "", "hover to preview · ↵ or click sets it", rings, "drag a screen to move it · " + rings, "click or ←→ a device", "↵ or click a mode", rings, "", "↵ or click selects an app", "", "drag the marks", "", ""]
    readonly property var r: Rules.store

    // глифы видов дома, секций deck и трея бара
    readonly property var icons: ({
        weather: "\u{F0595}", calendar: "\u{F00ED}", cpu: "\u{F061A}", ram: "\u{F035B}", gpu: "\u{F08AE}", disk: "\u{F02CA}",
        battery: "\u{F0079}", buds: "\u{F02CB}", player: "\u{F040A}", system: "\u{F0128}", github: "\u{F09B}", cat: "\u{F011B}", cava: "\u{F0EA2}",
        clock: "\u{F0150}", perf: "\u{F04C5}", net: "\u{F05A9}", media: "\u{F075A}",
        layout: "\u{F030C}", wifi: "\u{F05A9}", bluetooth: "\u{F00AF}", sound: "\u{F057E}", notes: "\u{F009A}",
        mode: "\u{F04C5}", power: "\u{F0425}"
    })
    // круглые виджеты дома, остальные — квадрат 40. ponytail: ram/gpu/disk/battery — догадка (кольца); решит Home — поправить
    readonly property var rounds: ["weather", "cpu", "ram", "gpu", "disk", "battery", "buds", "cava"]

    readonly property bool authorizing: region.authorizing
    // ---- открытие: сам себе анимация (у слоёв glyph в hypr no_anim). Раздел помнится между открытиями ----
    property bool shown: false
    property real t: shown ? 1 : 0
    Behavior on t { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
    function open() {
        Rules.ensureMonitors();
        Rules.ensureHibernate();
        pickMon = Hyprland.focusedMonitor?.name ?? "";
        shown = true;
        stage.forceActiveFocus();
    }
    function close() {
        if (home.dragging) home.cancelDrag();
        if (nameSave.running) { nameSave.stop(); Theme.state.name = name.text; }
        search.visible = false;
        shown = false;
    }
    function toggle() { shown ? close() : open(); }
    function go(i) {
        if (home.dragging) home.cancelDrag();
        sel = (i + sections.length) % sections.length;
        stage.forceActiveFocus(); // фокус в скрытом разделе потерялся бы
    }

    // экран, который настраивают DISPLAY и HOME: открылись — тот, где фокус; его отключили — первый
    property string pickMon
    readonly property var names: Quickshell.screens.map(s => s.name)
    readonly property string mon: names.includes(pickMon) ? pickMon : names[0] ?? ""
    readonly property bool multi: names.length > 1
    onMonChanged: { if (home.dragging) home.cancelDrag(); home.curId = ""; } // у другого экрана свой набор — выбор с прошлого мимо

    // ---- списки id в Theme.state: виджеты дома, секции deck, трей бара. Правим копию — JsonAdapter пишет файл на присваивание.
    // Все возвращают новый курсор. Виджеты — экрана mon: экранов несколько — правка даёт ему свой набор, пока не правили — общий ----
    function list(key) { return key === "widgets" ? Theme.scr(mon, "widgets") : Theme.state[key]; }
    function edit(key, f) {
        const a = list(key).slice();
        f(a);
        if (key === "widgets" && (multi || Theme.own(mon)?.widgets)) Theme.setScr(mon, "widgets", a);
        else Theme.state[key] = a;
    }
    function move(key, i, to) {
        if (to < 0 || to >= list(key).length || to === i) return i;
        edit(key, a => a.splice(to, 0, a.splice(i, 1)[0]));
        return to;
    }
    function cut(key, i) {
        const n = list(key).length;
        if (i >= n) return i;
        edit(key, a => a.splice(i, 1));
        return Math.max(0, Math.min(i, n - 2));
    }
    // ↵ на выбранном: следующий из all, которого ещё нет. В пустом списке — первый свободный
    function cycle(key, i, all) {
        const a = list(key);
        if (all.every(k => a.includes(k))) return i;
        i = Math.min(i, a.length);
        let j = all.indexOf(a[i]);
        do j = (j + 1) % all.length; while (a.includes(all[j]));
        edit(key, b => b[i] = all[j]);
        return i;
    }
    // лоток: есть — убрать, нет — поставить за выбранным
    function flip(key, w, cur) {
        const a = list(key), i = a.indexOf(w);
        if (i >= 0) {
            edit(key, b => b.splice(i, 1));
            return Math.max(0, Math.min(i < cur ? cur - 1 : cur, a.length - 2));
        }
        const at = Math.min(cur + 1, a.length);
        edit(key, b => b.splice(at, 0, w));
        return at;
    }
    // 2D-правка виджетов дома: сохраняет координаты (row, col) остальных виджетов; без реальных изменений не пишем и не форкаем экран
    function setWidgets(next) {
        const cur = list("widgets");
        if (next.length === cur.length && next.every((v, i) => v === cur[i])) return;
        if (multi || Theme.own(mon)?.widgets) Theme.setScr(mon, "widgets", next);
        else Theme.state.widgets = next;
    }
    // GitHub: add/remove the home widget and save a token from Prefs, then let the service reload.
    function setWidget(id, on) {
        const a = root.list("widgets");
        if (on === a.includes(id)) return;
        const res = on ? Bento.add(a, Theme.kinds, id) : Bento.remove(a, Theme.kinds, id);
        root.setWidgets(res.ids);
    }
    function connectGithub(t) {
        const s = (t || "").trim();
        if (s !== "") GitHub.saveToken(s);
        root.setWidget("github", true);
    }
    function ghNote(n) {
        return ({ "add token": "no token yet", loading: "connecting…", saving: "saving…", removing: "removing…",
                  offline: "offline", "check token": "token rejected", "bad reply": "bad reply",
                  "api error": "GitHub error", "no data": "no data", "save failed": "could not save" })[n] || n || "no token";
    }
    // клавиши списка в фокусе: ←→ выбрать, shift ←→ переставить, ↵/пробел — сменить вид, del — убрать. -1 — клавиша не наша
    function nav(e, key, cur, all) {
        const n = list(key).length, d = e.key === Qt.Key_Left ? -1 : e.key === Qt.Key_Right ? 1 : 0;
        if (d && (e.modifiers & Qt.ShiftModifier)) return move(key, cur, cur + d);
        if (d) return n ? (cur + d + n) % n : 0;
        if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space) return cycle(key, cur, all);
        if (e.key === Qt.Key_Delete || e.key === Qt.Key_Backspace) return cut(key, cur);
        return -1;
    }
    SystemClock { id: clock; enabled: root.visible; precision: SystemClock.Minutes }
    readonly property string hello: { const h = clock.date.getHours(); return h < 5 ? "Good night" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"; }
    readonly property string who: (Theme.state.name || Quickshell.env("USER")).replace(/&/g, "&amp;").replace(/</g, "&lt;")

    // имя и подпись текущего шелла — из его rice.json (тот же, что рисует приложение Rice)
    property var meta: ({})
    FileView { path: Quickshell.shellPath("rice.json"); onLoaded: try { root.meta = JSON.parse(text()); } catch (e) {} }
    // «switch shell» — читаем при визите во вкладку SHELL или открытии поиска настроек
    property int shells: 1
    property bool shellsRead: false
    Process {
        running: root.visible && (root.sel === 15 || search.visible) && !root.shellsRead
        command: [Quickshell.shellPath("../rice/rice"), "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.shellsRead = true;
                root.shells = text.trim().split("\n").filter(Boolean).length;
            }
        }
    }

    // Диалог polkit — обычное окно, ему нужны экран и клавиатура.
    visible: t > 0 && !region.authorizing
    anchors { left: true; right: true; top: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    // экранов несколько — по требованию: клик в окно на другом мониторе забирает клавиатуру, клик сюда — возвращает. Один —
    // Exclusive: иначе новое окно забрало бы клавиатуру под сплошным фоном, и стрелки и esc ушли бы в невидимое
    WlrLayershell.keyboardFocus: shown ? multi ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "glyph-prefs"

    Rectangle {
        anchors.fill: parent
        color: Theme.bg // сплошной: сквозь 5% просвечивали яркие куски окон позади
        opacity: root.t
        MouseArea { anchors.fill: parent; onClicked: stage.forceActiveFocus() } // мимо — только снять фокус; закрывает esc
    }

    Stage {
        id: stage
        opacity: root.t
        focus: true
        Keys.onPressed: e => {
            if (e.key === Qt.Key_Up) root.go(root.sel - 1);
            else if (e.key === Qt.Key_Down) root.go(root.sel + 1);
            else if (e.key === Qt.Key_Right && stage.activeFocus) stage.nextItemInFocusChain(true)?.forceActiveFocus();
            else if (e.key === Qt.Key_Escape) root.close();
            else if (e.key === Qt.Key_F && e.modifiers === Qt.ControlModifier) search.open("");
            else if (!(e.modifiers & (Qt.ControlModifier | Qt.MetaModifier | Qt.AltModifier))
                     && /[^\s\x00-\x1f\x7f-\x9f]/.test(e.text)) search.open(e.text);
            else return;
            e.accepted = true;
        }

        // разделы: выбранный крупно с красной точкой (пока печатают имя, красное — каретка, точка белеет)
        Column {
            x: 150 - 30 * (1 - root.t)
            anchors.verticalCenter: parent.verticalCenter
            spacing: 15
            Repeater {
                model: root.sections
                Row {
                    id: word
                    required property string modelData
                    required property int index
                    readonly property bool on: root.sel === index
                    spacing: 26
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: word.on
                        width: 26
                        height: 26
                        radius: 13
                        color: name.activeFocus ? Theme.fg : Theme.accent
                    }
                    // scale вместо анимации font.pixelSize: без перерисовки Doto на каждом кадре
                    Item {
                        readonly property real bigPx: word.modelData === "NOTIFICATIONS" ? 72 : 112
                        readonly property real sc: word.on ? 1 : 46 / bigPx
                        width: wordTxt.implicitWidth * wordTxt.scale
                        height: word.on ? (word.modelData === "NOTIFICATIONS" ? 66 : 98) : 42
                        Behavior on height { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
                        Num {
                            id: wordTxt
                            anchors.verticalCenter: parent.verticalCenter
                            text: word.modelData
                            font.pixelSize: parent.bigPx
                            transformOrigin: Item.Left
                            scale: parent.sc
                            color: word.on ? Theme.fg : Theme.mute
                            Behavior on scale { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
                            Behavior on color { ColorAnimation { duration: Theme.t } }
                        }
                    }
                    TapHandler { onTapped: root.go(word.index) }
                }
            }
        }

        Row {
            x: 150
            anchors { bottom: parent.bottom; bottomMargin: 70 }
            spacing: 34
            Lb { text: "↑↓ section" }
            Lb { text: "tab · ←→ change" }
            Lb {
                text: "type to search"
                TapHandler { onTapped: search.open("") }
                HoverHandler { cursorShape: Qt.PointingHandCursor }
            }
            Lb { visible: !!text; text: root.hints[root.sel] }
            Lb { text: "esc close"; TapHandler { onTapped: root.close() } }
        }

        // ---- HOME: 2D-сетка 3×3 в масштабе 168/220. Перетаскивание с сетки, из OFF GRID и прямо из лотка:
        // живой предпросмотр, умный сдвиг/обмен без разрушения остальных рядов, удаление уводом за край.
        // Экранов несколько — сверху какой: у каждого свой набор ----
        Page {
            id: home
            k: 0
            searchAliases: "виджеты рабочий стол"
            searchItems: [
                ["Widget layout", grid, "bento сетка раскладка"],
                root.multi && ["Home screen", homeScreen, "monitor экран монитор"],
                root.list("widgets").includes("cat") && ["Cat GIF", () => {
                    home.curId = "cat";
                    gifStrip.forceActiveFocus();
                }, "кот анимация"],
                ...homeTray.searchItems
            ]
            caption: `home${root.multi ? ` · ${root.mon.toLowerCase()}${Theme.scr(root.mon, "home") ? "" : " · hidden there, display shows it"}` : ""}`
                + ` · bento 3 × 3 · ${used} of 9 cells`
            readonly property var packed: Bento.pack(root.list("widgets"), Theme.kinds)
            readonly property var cells: packed.cells
            readonly property var placed: packed.placed
            readonly property var off: packed.off
            readonly property int used: placed.reduce((a, c) => a + c.span, 0)
            property string curId: ""
            readonly property var cur_: cells.find(c => c.id === curId) ?? cells[0] ?? null
            readonly property string activeId: cur_?.id ?? ""

            // состояние перетаскивания (с сетки, из OFF GRID или из нижнего лотка)
            property string dragId: ""
            property string dragSource: ""
            property real dragGrabX: 0
            property real dragGrabY: 0
            property real dragSceneX: 0
            property real dragSceneY: 0
            property string dragMode: "" // "place" | "off" | "remove" | "cancel"
            property var dragPreview: null
            readonly property bool dragging: dragId !== ""

            function select(id) {
                grid.forceActiveFocus();
                curId = id;
            }
            function toggleWidget(id) {
                const a = root.list("widgets");
                const has = cells.some(c => c.id === id);
                const res = has ? Bento.remove(a, Theme.kinds, id) : Bento.add(a, Theme.kinds, id);
                root.setWidgets(res.ids);
                curId = has ? "" : id;
            }
            function startDrag(id, source, scenePos, grabX, grabY) {
                grid.forceActiveFocus();
                curId = id;
                dragId = id;
                dragSource = source;
                dragGrabX = grabX;
                dragGrabY = grabY;
                updateDrag(scenePos);
            }
            function updateDrag(scenePos) {
                if (!dragId) return;
                const sp = stage.mapFromItem(null, scenePos.x, scenePos.y);
                dragSceneX = sp.x - dragGrabX;
                dragSceneY = sp.y - dragGrabY;

                const gp = grid.mapFromItem(null, scenePos.x, scenePos.y);
                const op = offBox.mapFromItem(null, scenePos.x, scenePos.y);
                const span = Theme.kinds[dragId] ?? 1;
                const overGrid = gp.x >= -44 && gp.x <= grid.width + 44 && gp.y >= -44 && gp.y <= grid.height + 44;
                const overOff = op.x >= -16 && op.x <= offBox.width + 16 && op.y >= -20 && op.y <= offBox.height + 24;

                if (overGrid) {
                    const leftX = gp.x - dragGrabX;
                    const topY = gp.y - dragGrabY;
                    const tCol = Math.max(0, Math.min(3 - span, Math.round(leftX / 184)));
                    const tRow = Math.max(0, Math.min(2, Math.round(topY / 184)));
                    dragMode = "place";
                    dragPreview = Bento.place(root.list("widgets"), Theme.kinds, dragId, tRow, tCol);
                } else if (dragSource === "grid" && overOff) {
                    const r = Bento.moveToOff(root.list("widgets"), Theme.kinds, dragId);
                    dragMode = "off";
                    dragPreview = { placed: r.placed, off: r.off, displaced: [], ids: r.ids, label: "park in off grid" };
                } else if (dragSource === "grid") {
                    const r = Bento.remove(root.list("widgets"), Theme.kinds, dragId);
                    dragMode = "remove";
                    dragPreview = { placed: r.placed, off: r.off, displaced: [], ids: r.ids, label: "drop to remove" };
                } else {
                    dragMode = "cancel";
                    dragPreview = null;
                }
            }
            function cancelDrag() {
                dragId = "";
                dragSource = "";
                dragMode = "";
                dragPreview = null;
            }
            function endDrag() {
                const mode = dragMode, prev = dragPreview, id = dragId;
                cancelDrag();
                if (!prev || mode === "cancel") return;
                root.setWidgets(prev.ids);
                curId = mode === "remove" ? "" : id;
            }

            Pick { id: homeScreen; visible: root.multi; label: "screen"; opts: root.names.map(n => n.toLowerCase()); cur: root.names.indexOf(root.mon); onPicked: i => root.pickMon = root.names[i] }

            Row {
                spacing: 60

                Item {
                    id: grid
                    width: 536
                    height: 536
                    activeFocusOnTab: true
                    Keys.onPressed: e => {
                        if (home.dragging) {
                            if (e.key === Qt.Key_Escape) home.cancelDrag();
                            e.accepted = true;
                            return;
                        }
                        const shift = !!(e.modifiers & Qt.ShiftModifier);
                        const id = home.activeId;
                        if (shift && (e.key === Qt.Key_Left || e.key === Qt.Key_Right || e.key === Qt.Key_Up || e.key === Qt.Key_Down)) {
                            if (!id) return;
                            const dr = e.key === Qt.Key_Up ? -1 : e.key === Qt.Key_Down ? 1 : 0;
                            const dc = e.key === Qt.Key_Left ? -1 : e.key === Qt.Key_Right ? 1 : 0;
                            root.setWidgets(Bento.moveStep(root.list("widgets"), Theme.kinds, id, dr, dc).ids);
                            home.curId = id;
                        } else if (e.key === Qt.Key_Left || e.key === Qt.Key_Right) {
                            const n = home.cells.length;
                            if (!n) return;
                            const idx = home.cells.findIndex(c => c.id === id);
                            const d = e.key === Qt.Key_Left ? -1 : 1;
                            home.curId = home.cells[(Math.max(0, idx) + d + n) % n].id;
                        } else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space) {
                            const all = Object.keys(Theme.kinds);
                            if (!id) {
                                const res = Bento.add(root.list("widgets"), Theme.kinds, all[0]);
                                root.setWidgets(res.ids);
                                home.curId = all[0];
                            } else {
                                const res = Bento.swapKind(root.list("widgets"), Theme.kinds, id, all);
                                root.setWidgets(res.ids);
                                home.curId = res.nextId;
                            }
                        } else if (e.key === Qt.Key_Delete || e.key === Qt.Key_Backspace) {
                            if (!id) return;
                            root.setWidgets(Bento.remove(root.list("widgets"), Theme.kinds, id).ids);
                            home.curId = "";
                        } else return;
                        e.accepted = true;
                    }
                    Repeater {
                        model: 9
                        Dots {
                            required property int index
                            x: index % 3 * 184
                            y: Math.floor(index / 3) * 184
                        }
                    }
                    // живой контур цели, куда сядет перетаскиваемый виджет
                    Rectangle {
                        id: dropTarget
                        readonly property bool active: home.dragging && home.dragMode === "place" && !!home.dragPreview
                        readonly property int tSpan: active ? (home.dragPreview.span ?? 1) : 1
                        readonly property bool round: active && root.rounds.includes(home.dragId)
                        readonly property bool displaces: active && (home.dragPreview.displaced?.length ?? 0) > 0
                        property bool ready: false
                        onActiveChanged: {
                            if (active) {
                                x = home.dragPreview.col * 184;
                                y = home.dragPreview.row * 184;
                                ready = true;
                            } else ready = false;
                        }
                        Connections {
                            target: home
                            function onDragPreviewChanged() {
                                if (dropTarget.active) {
                                    dropTarget.x = home.dragPreview.col * 184;
                                    dropTarget.y = home.dragPreview.row * 184;
                                }
                            }
                        }
                        visible: active
                        z: 2
                        width: tSpan * 168 + (tSpan - 1) * 16
                        height: 168
                        radius: round ? 84 : Theme.corner(168 * 0.18)
                        color: Theme.fade(displaces ? Theme.accent : Theme.fg, 0.08)
                        border { width: 2; color: displaces ? Theme.accent : Theme.fg }
                        Behavior on x { enabled: Rules.moving && dropTarget.ready; NumberAnimation { duration: 140; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
                        Behavior on y { enabled: Rules.moving && dropTarget.ready; NumberAnimation { duration: 140; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
                    }
                    Repeater {
                        model: home.placed
                        Tile {
                            id: gt
                            inGrid: true
                            x: (gt.previewSlot ? gt.previewSlot.col : gt.modelData.col) * 184
                            y: (gt.previewSlot ? gt.previewSlot.row : gt.modelData.row) * 184
                        }
                    }
                }

                Column {
                    width: 404
                    spacing: 12
                    Lb { text: "cells" }
                    Row {
                        spacing: 10
                        Num { id: usedN; text: home.used; font.pixelSize: 150 }
                        Num { anchors.baseline: usedN.baseline; text: "/9"; font.pixelSize: 54; color: Theme.mute }
                    }
                    Lb {
                        width: parent.width
                        elide: Text.ElideRight
                        color: home.dragging && (home.dragMode === "remove" || (home.dragPreview?.displaced?.length ?? 0) > 0) ? Theme.accent : Theme.grey
                        text: home.dragging
                            ? (home.dragPreview?.label ? `${home.dragId} · ${home.dragPreview.label}` : `${home.dragId} · drag onto grid`)
                            : !home.cur_ ? "empty · drag from tray or ↵"
                            : `${home.cur_.id} · ${home.cur_.span} cell${home.cur_.span > 1 ? "s" : ""}${home.cur_.fits ? "" : " · off grid"}`
                    }
                    // гифка кота (services/Gifs) — пока выбран кот. Клик или ←→ в фокусе
                    Column {
                        id: gifPick
                        visible: home.cur_?.id === "cat"
                        topPadding: 28
                        spacing: 12
                        Lb {
                            width: 404
                            elide: Text.ElideRight
                            text: `gif · ${Gifs.name(Gifs.cur)} · ${Gifs.sel + 1} of ${Gifs.list.length}`
                            color: gifStrip.activeFocus ? Theme.fg : Theme.grey
                        }
                        ListView {
                            id: gifStrip
                            width: 404
                            height: 58
                            orientation: ListView.Horizontal
                            spacing: (width - 6 * 58) / 5 // ровно шесть в ряд
                            clip: true
                            snapMode: ListView.SnapToItem
                            boundsBehavior: Flickable.StopAtBounds
                            keyNavigationEnabled: false
                            activeFocusOnTab: true
                            model: Gifs.list
                            currentIndex: Gifs.sel
                            onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)
                            Keys.onPressed: e => {
                                if (e.key === Qt.Key_Left) Gifs.step(-1);
                                else if (e.key === Qt.Key_Right) Gifs.step(1);
                                else return;
                                e.accepted = true;
                            }
                            delegate: Rectangle {
                                id: th
                                required property string modelData
                                required property int index
                                readonly property bool on: index === Gifs.sel
                                width: 58
                                height: 58
                                radius: Theme.corner(width * 0.18)
                                color: Theme.s1
                                border { width: on ? 2 : 1; color: on ? Theme.fg : Theme.s2 }
                                GifDots { anchors { fill: parent; margins: 6 } path: th.modelData; bg: th.color; playing: gifPick.visible && root.visible }
                                TapHandler {
                                    onTapped: {
                                        Gifs.pick(th.modelData);
                                        gifStrip.forceActiveFocus();
                                    }
                                }
                                HoverHandler { cursorShape: Qt.PointingHandCursor }
                            }
                        }
                    }
                    Item { width: 1; height: 28 }
                    Rectangle {
                        id: offBox
                        readonly property bool hot: home.dragging && home.dragMode === "off"
                        readonly property bool dropReady: home.dragging && home.dragSource === "grid"
                        width: parent.width
                        height: Math.max(124, offCol.implicitHeight + 24)
                        radius: Theme.corner(22)
                        color: hot ? Theme.fade(Theme.s2, 0.7) : "transparent"
                        border { width: hot || dropReady ? 1 : 0; color: hot ? Theme.fg : Theme.s3 }
                        Column {
                            id: offCol
                            x: 12
                            y: 12
                            width: parent.width - 24
                            spacing: 12
                            Lb {
                                color: offBox.hot ? Theme.fg : Theme.grey
                                text: offBox.hot ? "drop to park off grid"
                                    : home.off.length ? `off grid · ${home.off.length} · drag onto grid`
                                    : offBox.dropReady ? "off grid · drop here to park"
                                    : "everything fits"
                            }
                            Flow {
                                width: parent.width
                                spacing: 10
                                Repeater {
                                    model: home.off
                                    Tile { cell: 88; gap: 8; inGrid: false }
                                }
                            }
                        }
                    }
                }
            }

            Tray {
                id: homeTray
                ids: Object.keys(Theme.kinds)
                icons: root.icons
                used: home.cells.map(c => c.id)
                dim: home.off.map(c => c.id)
                widths: Theme.kinds
                draggable: true
                onToggled: key => home.toggleWidget(key)
                onDragStarted: (key, pos) => {
                    const span = Theme.kinds[key] ?? 1;
                    home.startDrag(key, "tray", pos, (span * 168 + (span - 1) * 16) / 2, 84);
                }
                onDragMoved: pos => home.updateDrag(pos)
                onDragEnded: home.endDrag()
            }
        }

        // ---- DECK: экран, снизу по центру — deck, справа — быстрые настройки; оба вылезают по наведению на свой край.
        // Секции deck по порядку, как в панели; лоток — какие есть ----
        Page {
            id: deck
            k: 1
            searchAliases: "панель"
            searchItems: [
                ["Deck layout", strip, "sections bottom edge раскладка секции панели"],
                ["Deck hover", deckHover, "bottom edge наведение"],
                ["Quick settings hover", quickHover, "right edge быстрые настройки наведение"],
                ...deckTray.searchItems
            ]
            caption: `deck · ${Theme.state.deck.length} of ${Theme.decks.length} sections · bottom edge`
            property int cur: 0
            // тянут секцию from (-1 — никого): dx — сдвиг курсора в px макета, at — где она в полосе, to — куда встанет
            property int from: -1
            property real dx: 0
            readonly property real at: Math.max(10, Math.min(10 + (Theme.state.deck.length - 1) * 104, 10 + from * 104 + dx))
            readonly property int to: Math.round((at - 10) / 104)

            Row {
                spacing: 40

                Mini {
                    // края, что ловят курсор: снизу — deck, справа — быстрые настройки
                    Seg {
                        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 8 }
                        width: 320
                        height: 4
                        n: 24
                        f: Theme.state.deckHover ? 1 : 0
                    }
                    Seg {
                        anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                        width: 4
                        height: 240
                        n: 16
                        vertical: true
                        f: Theme.state.quickHover ? 1 : 0
                    }

                    Rectangle {
                        id: strip
                        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 30 }
                        width: Math.max(1, Theme.state.deck.length) * 104 + 20
                        height: 116
                        radius: Theme.corner(40)
                        color: Theme.s1
                        border { width: 1; color: strip.activeFocus ? Theme.fg : Theme.s2 }
                        Behavior on width { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
                        activeFocusOnTab: true
                        Keys.onPressed: e => {
                            const c = root.nav(e, "deck", deck.cur, Theme.decks);
                            if (c < 0) return;
                            deck.cur = c;
                            e.accepted = true;
                        }

                        Lb { visible: !Theme.state.deck.length; anchors.centerIn: parent; text: "empty" }
                        Repeater {
                            model: Theme.state.deck
                            Item {
                                id: ds
                                required property string modelData
                                required property int index
                                readonly property bool on: deck.cur === index
                                readonly property bool hot: on && strip.activeFocus
                                // пока тянут: эта — за курсором, те, что между ней и местом броска, — на шаг к её месту
                                readonly property int slot: deck.from < 0 ? index
                                    : index > deck.from && index <= deck.to ? index - 1
                                    : index < deck.from && index >= deck.to ? index + 1 : index
                                x: dd.active ? deck.at : 10 + slot * 104
                                width: 104
                                height: strip.height
                                z: dd.active ? 1 : 0
                                Behavior on x {
                                    enabled: !dd.active
                                    NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide }
                                }

                                Column {
                                    anchors.centerIn: parent
                                    spacing: 10
                                    Rectangle {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: 56
                                        height: 56
                                        radius: 28
                                        color: ds.hot ? Theme.fg : Theme.s2
                                        border { width: ds.on && !ds.hot ? 1 : 0; color: Theme.fg }
                                        Icon { anchors.centerIn: parent; text: root.icons[ds.modelData] ?? ""; font.pixelSize: 24; color: ds.hot ? Theme.ink : Theme.fg }
                                    }
                                    Lb { anchors.horizontalCenter: parent.horizontalCenter; text: ds.modelData; px: 10; color: ds.on ? Theme.fg : Theme.grey }
                                }
                                TapHandler {
                                    onTapped: {
                                        strip.forceActiveFocus();
                                        deck.cur = deck.cur === ds.index ? root.cycle("deck", ds.index, Theme.decks) : ds.index;
                                    }
                                }
                                DragHandler {
                                    id: dd
                                    target: null
                                    yAxis.enabled: false
                                    // без target сдвиг — в px сцены, а Stage масштабирован
                                    onActiveTranslationChanged: deck.dx = activeTranslation.x / Theme.s
                                    onActiveChanged: {
                                        if (active) {
                                            deck.cur = ds.index;
                                            deck.from = ds.index;
                                            return;
                                        }
                                        // бросок — после сигнала: смена списка пересоздаёт секции, в том числе эту
                                        const from = deck.from, to = deck.to;
                                        Qt.callLater(() => {
                                            deck.from = -1;
                                            deck.cur = root.move("deck", from, to);
                                        });
                                    }
                                }
                            }
                        }
                    }
                }

                Column {
                    spacing: 14
                    Toggle { id: deckHover; width: 200; text: "deck · hover"; on: Theme.state.deckHover; onFlip: Theme.state.deckHover = !Theme.state.deckHover }
                    Toggle { id: quickHover; width: 200; text: "quick · hover"; on: Theme.state.quickHover; onFlip: Theme.state.quickHover = !Theme.state.quickHover }
                    Lb { topPadding: 6; text: "bottom edge · right edge"; px: 10 }
                }
            }

            Tray {
                id: deckTray
                ids: Theme.decks
                icons: root.icons
                used: Theme.state.deck
                onToggled: key => deck.cur = root.flip("deck", key, deck.cur)
            }
        }

        // ---- BAR: край — два экрана в миниатюре, клик выбирает. Трей — как в баре: слева столбиком (подписи сбоку), сверху
        // строкой (подписи под иконкой), по порядку; тянуть — вдоль бара. Лоток — что есть ----
        Page {
            id: bar
            k: 2
            searchAliases: "панель строка состояния"
            searchItems: [
                ["Bar layout", col, "tray items раскладка трей"],
                ["Bar position", edges, "top left edge край положение"],
                ["Window title", windowTitle, "заголовок окна"],
                ...barTray.searchItems
            ]
            caption: `bar · ${Theme.state.bar.length} of ${Theme.bars.length} in the tray · ${onTop ? "top" : "left"} edge`
            readonly property bool onTop: Theme.state.barAt === "top"
            readonly property real step: onTop ? 104 : 68 // слот вдоль бара
            property int cur: 0
            // тянут from (-1 — никого): d — сдвиг курсора вдоль бара в px макета, at — где он, to — куда встанет
            property int from: -1
            property real d: 0
            readonly property real at: Math.max(10, Math.min(10 + (Theme.state.bar.length - 1) * step, 10 + from * step + d))
            readonly property int to: Math.round((at - 10) / step)

            Grid {
                columns: bar.onTop ? 1 : 2
                columnSpacing: 200
                rowSpacing: 40

                Rectangle {
                    id: col
                    readonly property int n: Math.max(1, Theme.state.bar.length)
                    width: bar.onTop ? n * 104 + 20 : 88
                    height: bar.onTop ? 116 : n * 68 + 20
                    radius: Theme.corner(bar.onTop ? 40 : 44)
                    color: Theme.s1
                    border { width: 1; color: col.activeFocus ? Theme.fg : Theme.s2 }
                    Behavior on width { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
                    Behavior on height { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
                    activeFocusOnTab: true
                    Keys.onPressed: e => {
                        const c = root.nav(e, "bar", bar.cur, Theme.bars);
                        if (c < 0) return;
                        bar.cur = c;
                        e.accepted = true;
                    }

                    Lb { visible: !Theme.state.bar.length; anchors.centerIn: parent; text: "empty"; px: 10 }
                    Repeater {
                        model: Theme.state.bar
                        Item {
                            id: bs
                            required property string modelData
                            required property int index
                            readonly property bool on: bar.cur === index
                            readonly property bool hot: on && col.activeFocus
                            readonly property int slot: bar.from < 0 ? index
                                : index > bar.from && index <= bar.to ? index - 1
                                : index < bar.from && index >= bar.to ? index + 1 : index
                            // место вдоль бара: за курсором, пока тянут
                            property real pos: bd.active ? bar.at : 10 + slot * bar.step
                            Behavior on pos {
                                enabled: !bd.active
                                NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide }
                            }
                            x: bar.onTop ? pos : 0
                            y: bar.onTop ? 0 : pos
                            width: bar.onTop ? 104 : col.width
                            height: bar.onTop ? col.height : 68
                            z: bd.active ? 1 : 0

                            Rectangle {
                                id: bdot
                                x: (parent.width - width) / 2
                                y: bar.onTop ? 18 : (parent.height - height) / 2
                                width: 52
                                height: 52
                                radius: 26
                                color: bs.hot ? Theme.fg : Theme.s2
                                border { width: bs.on && !bs.hot ? 1 : 0; color: Theme.fg }
                                Icon { anchors.centerIn: parent; text: root.icons[bs.modelData] ?? ""; font.pixelSize: 22; color: bs.hot ? Theme.ink : Theme.fg }
                            }
                            Lb {
                                x: bar.onTop ? (parent.width - width) / 2 : parent.width + 24
                                y: bar.onTop ? bdot.y + bdot.height + 10 : (parent.height - height) / 2
                                text: bs.modelData
                                px: 10
                                color: bs.on ? Theme.fg : Theme.grey
                            }
                            TapHandler {
                                onTapped: {
                                    col.forceActiveFocus();
                                    bar.cur = bar.cur === bs.index ? root.cycle("bar", bs.index, Theme.bars) : bs.index;
                                }
                            }
                            DragHandler {
                                id: bd
                                target: null
                                xAxis.enabled: bar.onTop
                                yAxis.enabled: !bar.onTop
                                onActiveTranslationChanged: bar.d = (bar.onTop ? activeTranslation.x : activeTranslation.y) / Theme.s
                                onActiveChanged: {
                                    if (active) {
                                        bar.cur = bs.index;
                                        bar.from = bs.index;
                                        return;
                                    }
                                    const from = bar.from, to = bar.to;
                                    Qt.callLater(() => {
                                        bar.from = -1;
                                        bar.cur = root.move("bar", from, to);
                                    });
                                }
                            }
                        }
                    }
                }

                Column {
                    spacing: 14
                    Lb { text: "edge" }
                    // экраны с пилюлей у своего края; ←→ — другой
                    Row {
                        id: edges
                        spacing: 20
                        activeFocusOnTab: true
                        Keys.onPressed: e => {
                            if (e.key !== Qt.Key_Left && e.key !== Qt.Key_Right && e.key !== Qt.Key_Space && e.key !== Qt.Key_Return) return;
                            Theme.state.barAt = bar.onTop ? "left" : "top";
                            e.accepted = true;
                        }
                        Repeater {
                            model: ["left", "top"]
                            Column {
                                id: ed
                                required property string modelData
                                readonly property bool on: (modelData === "top") === bar.onTop
                                spacing: 10
                                Rectangle {
                                    width: 200
                                    height: 125
                                    radius: 18
                                    color: Theme.bg
                                    border { width: ed.on && edges.activeFocus ? 2 : 1; color: ed.on ? Theme.fg : Theme.s3 }
                                    Behavior on border.color { ColorAnimation { duration: Theme.t } }
                                    Rectangle {
                                        x: 10
                                        y: 10
                                        width: ed.modelData === "top" ? parent.width - 20 : 16
                                        height: ed.modelData === "top" ? 16 : parent.height - 20
                                        radius: Theme.corner(8)
                                        color: ed.on ? Theme.fg : Theme.s3
                                        Behavior on color { ColorAnimation { duration: Theme.t } }
                                    }
                                    TapHandler { onTapped: Theme.state.barAt = ed.modelData }
                                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                                }
                                Lb { anchors.horizontalCenter: parent.horizontalCenter; text: ed.modelData; px: 10; color: ed.on ? Theme.fg : Theme.grey }
                            }
                        }
                    }
                    Item { width: 1; height: 12 }
                    Toggle { id: windowTitle; width: 200; text: "window title"; on: Theme.state.barTitle; onFlip: Theme.state.barTitle = !Theme.state.barTitle }
                    Lb { topPadding: 6; text: bar.onTop ? "left of the clock" : "above the clock"; px: 10 }
                }
            }

            Tray {
                id: barTray
                ids: Theme.bars
                icons: root.icons
                used: Theme.state.bar
                onToggled: key => bar.cur = root.flip("bar", key, bar.cur)
            }
        }

        // ---- LOOK: дом в миниатюре следует за тумблерами; имя — в пилюлю; ниже — Lucent (прозрачность по элементам) ----
        Page {
            id: look
            k: 3
            searchAliases: "оформление внешний вид lucent glass transparency прозрачность стекло"
            searchItems: [
                ["Light theme", light, "dark светлая темная тема"],
                ["Dot grid", gridToggle, "dots точки сетка"],
                ["Orb", orb, "circle круг"],
                ["24 hours", clockFormat, "clock time format 12 am pm время часы формат"],
                ["Blink", blink, "clock colon мигание часы"],
                ["Edges", glyphEdges, "volume progress полосы громкость прогресс"],
                ["Wallpaper", wallpaper, "background обои фон"],
                ["Name", name, "greeting приветствие имя"],
                ["Lucent transparency", lucentBar, "glass frosted nothing os 5 прозрачность стекло"],
                ["Transparent bar", lucentBar, "lucent glass прозрачный бар панель"],
                ["Transparent deck", lucentDeck, "lucent glass dock прозрачный док дек"],
                ["Transparent widgets", lucentWidgets, "lucent glass home bento прозрачные виджеты"],
                ["Transparent terminal", lucentTerm, "lucent glass kitty терминал прозрачный"],
                ["Transparent quick settings", lucentQuick, "lucent glass быстрые настройки"],
                ["Transparent panels", lucentPanels, "lucent glass launcher calendar clipboard notes vpn прозрачные панели"],
                ["Transparent island", lucentIsland, "lucent glass notifications osd buds прозрачный остров уведомления"],
                ["Glass strength", glassDial, "lucent transparency opacity сила прозрачности стекло"]
            ]
            readonly property int glassCount: Theme.glassParts.filter(k => Theme.isGlass(k)).length
            // живой уровень прозрачности для миниатюры (пока крутят кольцо — без записи в glyph.json на каждый шаг)
            readonly property real previewAlpha: Theme.glassFillAlpha(glassDial.v)
            caption: `look · the home screen, live${glassCount ? ` · lucent ${glassCount}/${Theme.glassParts.length} · ${Math.round(glassDial.v)} %` : ""}`
            property bool dim: false // двоеточие погасло
            Timer { running: look.visible && root.visible && Theme.state.blink; interval: 500; repeat: true; onTriggered: look.dim = !look.dim }

            Row {
                spacing: 40

                Column {
                    spacing: 16

                    Mini {
                        barColor: Theme.isGlass("bar") ? Theme.fade(Theme.s1, look.previewAlpha) : Theme.s1
                        Orb { visible: Theme.state.orb; x: 400; y: 110; scale: 330 / 1100; transformOrigin: Item.TopLeft }
                        Row {
                            x: 60
                            y: 52
                            Num { id: hrs; text: Theme.hh(clock.date); font.pixelSize: 120 }
                            Num { text: ":"; font.pixelSize: 120; opacity: Theme.state.blink && look.dim ? 0.2 : 1 }
                            Num { text: Qt.formatTime(clock.date, "mm"); font.pixelSize: 120 }
                            Lb { visible: !Theme.state.clock24; anchors.baseline: hrs.baseline; leftPadding: 12; text: clock.date.getHours() < 12 ? "am" : "pm" }
                        }
                        Lb { x: 64; y: 172; text: Qt.locale("en_US").toString(clock.date, "dddd · d MMMM"); px: 11 }
                        Text {
                            x: 62
                            y: 232
                            textFormat: Text.StyledText
                            text: `${root.hello},<br><font color="${Theme.grey}">${root.who}.</font>`
                            font { family: Theme.ui; pixelSize: 30; weight: Font.Light }
                            lineHeight: 1.1
                            color: Theme.fg
                        }
                        // мини-виджеты дома справа — показывают прозрачность widgets поверх шара и сетки
                        Rectangle {
                            x: 492
                            y: 124
                            width: 108
                            height: 108
                            radius: 54
                            color: Theme.isGlass("widgets") ? Theme.fade(Theme.s1, look.previewAlpha) : Theme.s1
                            border { width: 1; color: Theme.rim("widgets") }
                            Behavior on color { ColorAnimation { duration: Theme.t } }
                            Behavior on border.color { ColorAnimation { duration: Theme.t } }
                            Ring { anchors { fill: parent; margins: 8 } n: 28; dot: 3; f: 0.68 }
                            Num { anchors.centerIn: parent; text: "22°"; font.pixelSize: 28 }
                        }
                        Rectangle {
                            x: 612
                            y: 124
                            width: 108
                            height: 108
                            radius: Theme.corner(22)
                            color: Theme.isGlass("widgets") ? Theme.fade(Theme.s1, look.previewAlpha) : Theme.s1
                            border { width: 1; color: Theme.rim("widgets") }
                            Behavior on color { ColorAnimation { duration: Theme.t } }
                            Behavior on border.color { ColorAnimation { duration: Theme.t } }
                            Column {
                                x: 14
                                y: 14
                                spacing: 4
                                Lb { text: Qt.locale("en_US").standaloneMonthName(clock.date.getMonth(), Locale.ShortFormat); px: 9 }
                                Num { text: clock.date.getDate(); font.pixelSize: 48 }
                            }
                        }
                        Rectangle {
                            x: 492
                            y: 244
                            width: 228
                            height: 108
                            radius: Theme.corner(22)
                            color: Theme.isGlass("widgets") ? Theme.fade(Theme.s1, look.previewAlpha) : Theme.s1
                            border { width: 1; color: Theme.rim("widgets") }
                            Behavior on color { ColorAnimation { duration: Theme.t } }
                            Behavior on border.color { ColorAnimation { duration: Theme.t } }
                            Column {
                                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 18 }
                                spacing: 12
                                Lb { text: "widgets · lucent"; px: 9 }
                                Seg { width: parent.width; height: 4; n: 18; f: 0.55 }
                            }
                        }
                        // Glyph-полосы: справа громкость, снизу прогресс
                        Seg { visible: Theme.state.edges; x: parent.width - 12; y: 140; width: 4; height: 200; n: 12; f: 0.6; vertical: true }
                        Seg { visible: Theme.state.edges; x: 230; y: parent.height - 10; width: 300; height: 4; n: 24; f: 0.4 }
                    }

                    // имя в приветствии; пусто — $USER
                    Rectangle {
                        width: 760
                        height: 72
                        radius: Theme.corner(36)
                        color: Theme.s2
                        border { width: name.activeFocus ? 1 : 0; color: Theme.fg }
                        Lb { id: nameL; x: 30; anchors.verticalCenter: parent.verticalCenter; text: "name"; color: name.activeFocus ? Theme.fg : Theme.grey }
                        TextInput {
                            id: name
                            anchors { left: nameL.right; leftMargin: 24; right: parent.right; rightMargin: 30; verticalCenter: parent.verticalCenter }
                            text: Theme.state.name
                            maximumLength: 24
                            activeFocusOnTab: true
                            font { family: Theme.ui; pixelSize: 24 }
                            color: Theme.fg
                            selectionColor: Theme.s3
                            clip: true
                            onTextEdited: nameSave.restart()
                            onEditingFinished: { nameSave.stop(); if (Theme.state.name !== text) Theme.state.name = text; }
                            Timer { id: nameSave; interval: 300; onTriggered: if (Theme.state.name !== name.text) Theme.state.name = name.text }
                            cursorDelegate: Rectangle {
                                width: 2
                                color: name.activeFocus ? Theme.accent : "transparent"
                                Timer { running: name.activeFocus; interval: 500; repeat: true; onTriggered: parent.opacity = 1 - parent.opacity }
                            }
                            Text { visible: !name.text; text: Quickshell.env("USER"); font: name.font; color: Theme.mute }
                            Keys.onPressed: e => {
                                if (e.key === Qt.Key_Up || e.key === Qt.Key_Down) root.go(root.sel + (e.key === Qt.Key_Up ? -1 : 1));
                                else if (e.key === Qt.Key_Escape || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) stage.forceActiveFocus();
                                else return;
                                e.accepted = true;
                            }
                        }
                    }
                }

                Column {
                    spacing: 14
                    Toggle { id: light; width: 200; text: "light"; on: Theme.light; onFlip: Theme.setLight(!Theme.light) }
                    Toggle { id: gridToggle; width: 200; text: "dot grid"; on: Theme.state.grid; onFlip: Theme.state.grid = !Theme.state.grid }
                    Toggle { id: orb; width: 200; text: "orb"; on: Theme.state.orb; onFlip: Theme.state.orb = !Theme.state.orb }
                    Toggle { id: clockFormat; width: 200; text: "24 hours"; on: Theme.state.clock24; onFlip: Theme.state.clock24 = !Theme.state.clock24 }
                    Toggle { id: blink; width: 200; text: "blink"; on: Theme.state.blink; onFlip: Theme.state.blink = !Theme.state.blink }
                    Toggle { id: glyphEdges; width: 200; text: "edges"; on: Theme.state.edges; onFlip: Theme.state.edges = !Theme.state.edges }
                    Act {
                        icon: "\u{F02E9}"
                        id: wallpaper
                        text: "wallpaper"
                        onHit: {
                            root.close();
                            root.wallRequested();
                        }
                    }
                }
            }

            // Lucent (Nothing OS 5): прозрачное матовое стекло по отдельным элементам + сила прозрачности
            Row {
                spacing: 40

                Column {
                    width: 760
                    spacing: 14

                    Item {
                        width: parent.width
                        height: 18
                        Lb { text: "lucent · transparency" + (Rules.blurOn ? "" : " · blur off") }
                        Row {
                            anchors.right: parent.right
                            spacing: 18
                            Lb {
                                text: "all"
                                color: look.glassCount < Theme.glassParts.length ? Theme.fg : Theme.mute
                                TapHandler { onTapped: Theme.setAllGlass(true) }
                                HoverHandler { cursorShape: Qt.PointingHandCursor }
                            }
                            Lb {
                                text: "none"
                                color: look.glassCount > 0 ? Theme.fg : Theme.mute
                                TapHandler { onTapped: Theme.setAllGlass(false) }
                                HoverHandler { cursorShape: Qt.PointingHandCursor }
                            }
                        }
                    }

                    Grid {
                        columns: 4
                        columnSpacing: 12
                        rowSpacing: 14
                        Toggle { id: lucentBar; width: 181; text: "bar"; on: Theme.isGlass("bar"); onFlip: Theme.setGlass("bar", !on) }
                        Toggle { id: lucentDeck; width: 181; text: "deck"; on: Theme.isGlass("deck"); onFlip: Theme.setGlass("deck", !on) }
                        Toggle { id: lucentWidgets; width: 181; text: "widgets"; on: Theme.isGlass("widgets"); onFlip: Theme.setGlass("widgets", !on) }
                        Toggle { id: lucentTerm; width: 181; text: "terminal"; on: Theme.isGlass("term"); onFlip: Theme.setGlass("term", !on) }
                        Toggle { id: lucentQuick; width: 181; text: "quick"; on: Theme.isGlass("quick"); onFlip: Theme.setGlass("quick", !on) }
                        Toggle { id: lucentPanels; width: 181; text: "panels"; on: Theme.isGlass("panels"); onFlip: Theme.setGlass("panels", !on) }
                        Toggle { id: lucentIsland; width: 181; text: "island"; on: Theme.isGlass("island"); onFlip: Theme.setGlass("island", !on) }
                    }
                }

                Item {
                    width: 200
                    height: 174
                    Dial {
                        id: glassDial
                        anchors.horizontalCenter: parent.horizontalCenter
                        size: 136
                        from: 15
                        to: 85
                        step: 5
                        label: "glass · %"
                        value: Theme.state.glassAlpha
                        onMoved: v => Theme.state.glassAlpha = v
                    }
                }
            }
        }

        // ---- STYLE: откуда цвет и куда он ложится. Сверху — рабочий стол в палитре образца под курсором или в фокусе (нет
        // такого — в нынешней): бар, быстрые настройки, kitty, плеер, полоса Glyph; справа от него — роли выносками, как на
        // чертеже: какой цвет где. Под ним откуда цвет и тема; дальше — что у источника: обои точками (клик — пикер), их тона
        // и варианты (кольцо — сколько цвета) или палитры по группам. Выбор тот же, что style в лаунчере (Theme.styles).
        // Образцы по индексу: новый Theme.styles на каждый выбор не пересоздаёт кружки, и фокус остаётся где был ----
        Page {
            id: tint
            k: 4
            searchAliases: "цвета стиль"
            readonly property var styleList: root.visible && (tint.visible || search.visible) ? Theme.buildStyles() : []
            searchItems: {
                const items = [
                    ["Color source", colorSource, "nothing wallpaper palette material you цвет палитра"],
                    ["Theme", themeMode, "light dark светлая темная тема"],
                    Theme.state.paint === "wall" && Theme.tones.length > 0
                        && ["Color variant", () => variants.itemAt(0)?.forceActiveFocus(), "material you вариант"]
                ];
                const isPalette = Theme.state.paint === "scheme";
                tint.styleList.slice(1, -1).forEach((block, index) => {
                    block.items.forEach((item, i) => {
                        items.push([item.name, () => {
                            const swatches = isPalette ? paletteGroups.itemAt(index)?.swatches
                                : block.head === "tones" ? tones : variants;
                            swatches?.itemAt(i)?.forceActiveFocus();
                        }, isPalette ? "palette палитра" : block.head]);
                    });
                });
                return items;
            }
            property Item hot: null // образец под курсором или в фокусе
            readonly property var p: hot?.item.pal ?? Theme.pal
            readonly property string src: Theme.state.paint === "scheme" ? (Theme.pal.group === "more" ? "" : Theme.pal.group + " ") + Theme.pal.name
                : Theme.state.paint === "wall" && Theme.tones.length ? `wallpaper · ${Theme.pal.name}` : "nothing"
            caption: `style · ${src} · ${Theme.light ? "light" : "dark"}` + (hot && !hot.item.now ? `   →   ${hot.item.name} · ↵ sets it` : "")
            function block(h) { return styleList.find(b => b.head === h)?.items ?? []; }
            function peek(sw) {
                if (sw.peek) hot = sw;
                else if (hot === sw) hot = null;
            }

            Desk { p: tint.p; active: root.visible && tint.visible }

            Row {
                spacing: 24
                Pick {
                    id: colorSource
                    label: "from"
                    opts: ["nothing", "wall", "palette"]
                    cur: ["", "wall", "scheme"].indexOf(Theme.state.paint)
                    onPicked: i => Theme.state.paint = ["", "wall", "scheme"][i]
                }
                Pick { id: themeMode; label: "theme"; opts: ["dark", "light"]; cur: Theme.light ? 1 : 0; onPicked: i => Theme.setLight(i === 1) }
            }

            // что у источника. Высота одна на все: Page по центру, и макет не прыгал бы при смене источника. ponytail: 300 — на
            // глаз, палитры в два ряда; вырастет — Item растёт за ним
            Item {
                width: 1040
                height: Math.max(300, own.height)
                Column {
                    id: own
                    spacing: 28
                    Lb { visible: !Theme.state.paint; text: "black · white dots · one red — nothing to pick"; color: Theme.mute }
                    Row {
                        visible: Theme.state.paint === "wall"
                        spacing: 34
                        // обои точками; клик — пикер
                        Rectangle {
                            width: 168
                            height: 105
                            radius: Theme.corner(14)
                            color: "transparent"
                            border { width: Theme.wall ? 0 : 1; color: Theme.s3 }
                            Image {
                                anchors.fill: parent
                                source: root.visible && visible ? Theme.url(Theme.wallSrc(Theme.wall)) : "" // не видно — без текстуры
                                fillMode: Image.PreserveAspectCrop
                                sourceSize: Qt.size(336, 210)
                                asynchronous: true
                                layer.enabled: true
                                layer.effect: Dm { step: 4 }
                            }
                            Lb { visible: !Theme.wall; anchors.centerIn: parent; px: 10; text: "no wallpaper" }
                            TapHandler {
                                onTapped: {
                                    root.close();
                                    root.wallRequested();
                                }
                            }
                            HoverHandler { cursorShape: Qt.PointingHandCursor }
                        }
                        Column {
                            spacing: 6
                            Lb { text: Theme.tones.length ? "tones · from the wallpaper" : "no colour in it · click it for another" }
                            Row {
                                Repeater {
                                    id: tones
                                    model: tint.block("tones").length
                                    Swatch { id: tw; item: tint.block("tones")[index] ?? ({ name: "" }); onPeekChanged: tint.peek(tw) }
                                }
                            }
                        }
                    }
                    Column {
                        visible: Theme.state.paint === "wall" && Theme.tones.length > 0
                        spacing: 6
                        Lb { text: "variant · how much colour, like material you" }
                        Row {
                            Repeater {
                                id: variants
                                model: tint.block("variant").length
                                Swatch { id: vw; item: tint.block("variant")[index] ?? ({ name: "" }); onPeekChanged: tint.peek(vw) }
                            }
                        }
                    }
                    // палитры по группам — блоки между source и theme
                    Flow {
                        visible: Theme.state.paint === "scheme"
                        width: 1040
                        spacing: 40
                        Repeater {
                            id: paletteGroups
                            model: Theme.state.paint === "scheme" ? Math.max(0, tint.styleList.length - 2) : 0
                            Column {
                                id: sb
                                property alias swatches: paletteSwatches
                                required property int index
                                readonly property var block: tint.styleList[index + 1] ?? ({ head: "", items: [] })
                                spacing: 6
                                Lb { text: sb.block.head }
                                Row {
                                    Repeater {
                                        id: paletteSwatches
                                        model: sb.block.items.length
                                        Swatch { id: pw; item: sb.block.items[index] ?? ({ name: "" }); onPeekChanged: tint.peek(pw) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // ---- WINDOWS: рабочий стол с двумя окнами по живым значениям колец. Анимация окон — только если motion ----
        Page {
            k: 5
            searchAliases: "окна hyprland"
            searchItems: [
                ["Blur", blur, "размытие"],
                ["Shadow", shadow, "shadows тени"],
                ["Motion", motion, "animation анимация"],
                ["Gaps in", gIn, "inner spacing внутренние отступы"],
                ["Gaps out", gOut, "outer spacing внешние отступы"],
                ["Border", bord, "border width рамка обводка"],
                ["Rounding", rnd, "window corners углы скругление"],
                ["Panel corners", pan, "panels radius углы панелей"]
            ]
            caption: `windows · hyprland · gaps ${gIn.v} / ${gOut.v} · border ${bord.v} · rounding ${rnd.v} · panels ${pan.v} %`

            Row {
                spacing: 40

                Mini {
                    id: desk
                    Repeater {
                        model: 2
                        Rectangle {
                            id: wnd
                            required property int index
                            readonly property real o: gOut.v * desk.k
                            readonly property real l: 78 * Theme.s * desk.k + o // бар 64 + отступ 14, в логических px
                            readonly property real w: (desk.width - (at === "top" ? o : l) - o - 2 * gIn.v * desk.k) / 2
                            readonly property string at: Theme.state.barAt
                            x: (at !== "top" ? l : o) + (index ? w + 2 * gIn.v * desk.k : 0)
                            y: at === "top" ? l : o
                            width: w
                            height: desk.height - (at === "top" ? l : o) - o
                            radius: rnd.v * desk.k
                            color: Theme.s1
                            border { width: bord.v ? Math.max(1, bord.v * desk.k) : 0; color: index ? Theme.s3 : Theme.fg }
                            Behavior on x { enabled: root.r.motion; NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
                            Behavior on y { enabled: root.r.motion; NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
                            Behavior on width { enabled: root.r.motion; NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
                            Behavior on height { enabled: root.r.motion; NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }

                            Column {
                                x: 20
                                y: 20
                                spacing: 9
                                Lb { text: wnd.index ? "zen" : "kitty"; px: 10; color: wnd.index ? Theme.mute : Theme.grey }
                                Repeater {
                                    model: [0.7, 0.45, 0.85, 0.3, 0.6, 0.5]
                                    Rectangle {
                                        required property real modelData
                                        width: (wnd.width - 40) * modelData
                                        height: 5
                                        radius: 2.5
                                        color: Theme.s3
                                    }
                                }
                            }
                        }
                    }
                }

                // ponytail: blur и тени в макете не видны (плоский чёрный) — только тумблеры
                Column {
                    spacing: 14
                    Toggle { id: blur; width: 200; text: "blur"; on: root.r.blur; onFlip: { root.r.blur = !root.r.blur; Theme.apply(); } }
                    Toggle { id: shadow; width: 200; text: "shadow"; on: root.r.shadow; onFlip: { root.r.shadow = !root.r.shadow; Theme.apply(); } }
                    Toggle { id: motion; width: 200; text: "motion"; on: root.r.motion; onFlip: { root.r.motion = !root.r.motion; Rules.motion(); } }
                }
            }

            Row {
                spacing: 40
                Dial { id: gIn; label: "gaps in"; to: 30; value: root.r.gapsIn; onMoved: v => { root.r.gapsIn = v; Theme.apply(); } }
                Dial { id: gOut; label: "gaps out"; to: 60; value: root.r.gapsOut; onMoved: v => { root.r.gapsOut = v; Theme.apply(); } }
                Dial { id: bord; label: "border"; to: 6; n: 24; value: root.r.border; onMoved: v => { root.r.border = v; Theme.apply(); } }
                Dial { id: rnd; label: "rounding"; to: 40; value: Theme.state.rounding; onMoved: v => Theme.state.rounding = v } // shell.qml сам зовёт Theme.apply
                Dial { id: pan; label: "panels"; to: 100; step: 5; value: Theme.state.corners; onMoved: v => Theme.state.corners = v } // углы шелла, %
            }
        }

        // ---- DISPLAY: экраны, как их расставил hypr (клик или ←→ — выбрать); всё ниже — выбранного: яркость (у встроенного),
        // логические px, масштаб и герцы, бар и дом на нём. Ночник — на все ----
        Page {
            id: disp
            k: 6
            searchAliases: "экран дисплей монитор"
            searchItems: [
                ["Monitor arrangement", map, "screen resolution logical pixels расположение разрешение " + root.names.join(" ")],
                ["Scale", displayScale, "scaling масштаб"],
                ["Refresh rate", refresh, "hz герцы герцовка частота обновления"],
                ["Bar on this screen", screenBar, "панель на экране"],
                ["Home on this screen", screenHome, "виджеты на экране"],
                Object.keys(Rules.store.outs).length > 0 && ["Hypr config", resetOuts, "reset display сброс"],
                ["Night light", nightLight, "blue light ночной свет"],
                ["Warmth", warmth, "color temperature kelvin теплота цветовая температура"],
                disp.backlightAvailable && ["Brightness", () => disp.focusBacklight(brightness), "backlight яркость подсветка"],
                disp.backlightAvailable && ["Brightness step", () => disp.focusBacklight(brightnessStep), "шаг яркости"]
            ]
            readonly property var m: Rules.mons.find(x => x.name === root.mon) ?? Rules.mon
            readonly property var w: Rules.want(m)
            readonly property bool backlightAvailable: Sys.hasBri && root.names.includes(Rules.mon.name)
            function focusBacklight(item) {
                root.pickMon = Rules.mon.name;
                item.forceActiveFocus();
            }
            caption: `display · ${m.name.toLowerCase()} · ${m.w} × ${m.h} · ${m.hz} hz`

            Row {
                spacing: 60
                Column {
                    z: 1 // тянут экран за край схемы — поверх кольца яркости
                    spacing: 22
                    Item {
                        id: map
                        readonly property var ms: Rules.mons
                        // тянут экран held: at — куда он встанет (логические px); держим там, пока hypr не ответит новыми мониторами
                        property string held: ""
                        property var at: null
                        onMsChanged: held = ""
                        readonly property real x0: Math.min(...ms.map(m => m.x))
                        readonly property real y0: Math.min(...ms.map(m => m.y))
                        readonly property real bw: Math.max(...ms.map(m => m.x + m.lw)) - x0
                        readonly property real bh: Math.max(...ms.map(m => m.y + m.lh)) - y0
                        readonly property real k: Math.min(width / bw, height / bh)
                        width: 560
                        height: 320
                        activeFocusOnTab: true
                        Keys.onPressed: e => {
                            const d = e.key === Qt.Key_Left ? -1 : e.key === Qt.Key_Right ? 1 : 0, n = root.names.length;
                            if (!d || !n) return;
                            root.pickMon = root.names[(root.names.indexOf(root.mon) + d + n) % n];
                            e.accepted = true;
                        }
                        Repeater {
                            model: map.ms
                            Rectangle {
                                id: sc
                                required property var modelData
                                readonly property bool on: modelData.name === root.mon
                                readonly property var p: map.held === modelData.name && map.at ? map.at : modelData
                                x: (map.width - map.bw * map.k) / 2 + (p.x - map.x0) * map.k + 5
                                y: (map.height - map.bh * map.k) / 2 + (p.y - map.y0) * map.k + 5
                                z: map.held === modelData.name ? 1 : 0
                                width: modelData.lw * map.k - 10
                                height: modelData.lh * map.k - 10
                                radius: Theme.corner(18)
                                color: Theme.bg
                                border { width: sc.on && map.activeFocus ? 2 : 1; color: sc.on ? Theme.fg : Theme.s3 }
                                Behavior on border.color { ColorAnimation { duration: Theme.t } }
                                Image {
                                    anchors { fill: parent; margins: 12 }
                                    fillMode: Image.Tile
                                    source: "data:image/svg+xml," + encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><circle cx="5" cy="5" r="1.5" fill="#${Theme.hex(sc.on ? Theme.mute : Theme.s2)}"/></svg>`)
                                }
                                Column {
                                    anchors.centerIn: parent
                                    spacing: 6
                                    Lb { anchors.horizontalCenter: parent.horizontalCenter; text: sc.modelData.name; color: sc.on ? Theme.fg : Theme.grey }
                                    Lb { anchors.horizontalCenter: parent.horizontalCenter; text: `${sc.modelData.w} × ${sc.modelData.h}`; px: 10 }
                                }
                                TapHandler {
                                    onTapped: {
                                        root.pickMon = sc.modelData.name;
                                        map.forceActiveFocus();
                                    }
                                }
                                HoverHandler { cursorShape: root.multi ? Qt.OpenHandCursor : Qt.PointingHandCursor }
                                // тянуть — к соседу встаёт вплотную (Rules.dock); бросили — Rules.place. Пока hypr не ответил на
                                // прошлый бросок, не тянется: расчёт шёл бы от старых мест. Без target сдвиг — в px сцены, а Stage
                                // масштабирован
                                DragHandler {
                                    target: null
                                    enabled: root.multi && (!map.held || active)
                                    cursorShape: Qt.ClosedHandCursor
                                    onActiveTranslationChanged: {
                                        if (!active) return;
                                        const m = sc.modelData, k = Theme.s * map.k;
                                        map.at = Rules.dock({ x: m.x + activeTranslation.x / k, y: m.y + activeTranslation.y / k, w: m.lw, h: m.lh },
                                                           map.ms.filter(o => o.name !== m.name), 16 / map.k);
                                    }
                                    onActiveChanged: {
                                        const m = sc.modelData;
                                        if (active) {
                                            root.pickMon = m.name;
                                            map.at = null;
                                            map.held = m.name;
                                            return;
                                        }
                                        if (map.at && (map.at.x !== m.x || map.at.y !== m.y)) Rules.place(m.name, map.at.x, map.at.y);
                                        else map.held = "";
                                    }
                                }
                            }
                        }
                    }
                    Row {
                        spacing: 14
                        Num { id: resW; text: disp.m.lw; font.pixelSize: 72 }
                        Num { anchors.baseline: resW.baseline; text: "×"; font.pixelSize: 40; color: Theme.mute }
                        Num { anchors.baseline: resW.baseline; text: disp.m.lh; font.pixelSize: 72 }
                    }
                    Lb { text: "logical pixels" }
                }
                // подсветка — у встроенного; внешние по DDC — нет (services/Backlight)
                Column {
                    visible: disp.backlightAvailable && disp.m.name === Rules.mon.name
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 22
                    Dial { id: brightness; anchors.horizontalCenter: parent.horizontalCenter; size: 300; n: 60; live: true; label: "brightness"; value: Math.round(Sys.bri * 100); onMoved: v => Sys.setBri(v / 100) }
                    // шаг клавиш яркости: делений на шкалу (Backlight.steps)
                    Pick { id: brightnessStep; anchors.horizontalCenter: parent.horizontalCenter; label: "step"; opts: ["2.5%", "5%", "10%"]; cur: [40, 20, 10].indexOf(Theme.state.briSteps); onPicked: i => Theme.state.briSteps = [40, 20, 10][i] }
                }
            }
            Row {
                spacing: 24
                Pick { id: displayScale; label: "scale"; opts: Rules.scales; cur: disp.w.scale ? Rules.scales.indexOf(String(disp.w.scale)) : 0; onPicked: i => Rules.set(disp.m.name, "scale", i ? +Rules.scales[i] : 0) }
                // частот бывает и пять, и восемь (телевизор, 165 Гц) — уже сегменты, чтобы строка не ушла за край холста
                Pick { id: refresh; label: "hz"; seg: Math.min(104, 416 / opts.length); opts: disp.m.rates.map(String); cur: disp.m.rates.indexOf(disp.w.refresh); onPicked: i => Rules.set(disp.m.name, "refresh", disp.m.rates[i]) }
            }
            // и на одном экране: бар сняли с ноутбука в доке, отстыковали — вернуть его можно только здесь
            Row {
                spacing: 20
                Toggle { id: screenBar; text: "bar"; on: Theme.scr(root.mon, "bar"); onFlip: Theme.setScr(root.mon, "bar", !on) }
                Toggle { id: screenHome; text: "home"; on: Theme.scr(root.mon, "home"); onFlip: Theme.setScr(root.mon, "home", !on) }
                Lb { anchors.verticalCenter: parent.verticalCenter; leftPadding: 10; text: "on this screen · its widgets — in home" }
                // свои места, масштаб и герцы внешних — забыть, снова как в конфиге hypr (Rules.forget)
                Act { id: resetOuts; visible: Object.keys(Rules.store.outs).length > 0; icon: "\u{F0450}"; text: "hypr config"; onHit: Rules.forget() }
            }
            Row {
                spacing: 40
                Toggle { id: nightLight; anchors.verticalCenter: parent.verticalCenter; text: "night light"; on: Sys.night; onFlip: Sys.toggleNight() }
                Dial { id: warmth; label: "warmth · k · all screens"; from: 2500; to: 6500; step: 100; value: root.r.warmth; onMoved: v => { root.r.warmth = v; if (root.r.night) Rules.night(); } }
            }
        }

        // ---- AUDIO: output and input — volume, mute, level, the default device (prefs/Audio) ----
        Page {
            id: audioPage
            k: 7
            searchAliases: "звук аудио"
            searchItems: aud.searchItems
            caption: aud.caption
            Audio { id: aud; live: audioPage.visible && root.shown }
        }

        // ---- POWER: режимы питания (Rules.modes) — четыре круга, кольцо горит по силе, выбранный белый.
        // ultra — power saver и ещё 60 Гц, без анимаций, blur и теней поверх настроек ----
        Page {
            k: 8
            searchAliases: "питание"
            searchItems: [
                ...Rules.modes.slice(0, Rules.modeCount).map((mode, index) => [
                    mode.name, () => powerModes.itemAt(index)?.forceActiveFocus(),
                    `power profile ${mode.what} ${["ультра экономия", "экономия", "баланс", "производительность"][index]}`
                ])
            ]
            caption: `power · ${Rules.modes[Rules.mode].what} · ${Rules.hz} hz`

            Row {
                spacing: 32
                Repeater {
                    id: powerModes
                    model: Rules.modes.slice(0, Rules.modeCount)
                    Rectangle {
                        id: pc
                        required property var modelData
                        required property int index
                        readonly property bool on: Rules.mode === index
                        width: 230
                        height: 230
                        radius: 115
                        color: on ? Theme.fg : Theme.s1
                        border { width: activeFocus ? 2 : 1; color: activeFocus || on ? Theme.fg : Theme.s2 }
                        Behavior on color { ColorAnimation { duration: Theme.t } }
                        activeFocusOnTab: true
                        Keys.onPressed: e => {
                            if (e.key !== Qt.Key_Return && e.key !== Qt.Key_Enter && e.key !== Qt.Key_Space) return;
                            Rules.setMode(index);
                            e.accepted = true;
                        }
                        Ring { anchors { fill: parent; margins: 14 } n: 40; dot: 6; f: (pc.index + 1) / 4; on: pc.on ? Theme.ink : Theme.fg; off: pc.on ? Theme.mute : Theme.s3 }
                        Column {
                            anchors.centerIn: parent
                            spacing: 10
                            Num { anchors.horizontalCenter: parent.horizontalCenter; text: pc.modelData.short; font.pixelSize: 54; color: pc.on ? Theme.ink : Theme.fg }
                            Lb { anchors.horizontalCenter: parent.horizontalCenter; text: pc.modelData.name; color: pc.on ? Theme.ink : Theme.grey }
                        }
                        TapHandler { onTapped: Rules.setMode(pc.index) }
                        HoverHandler { cursorShape: Qt.PointingHandCursor }
                    }
                }
            }
            Lb { text: Rules.store.ultra ? `ultra · ${Rules.rates[0]} hz, no motion, no blur, no shadows — your settings come back when you leave` : "cpu profile only · hz, motion and looks stay yours" }
            Lb { visible: !PowerProfiles.hasPerformanceProfile; text: "no performance profile on this machine" }
        }

        // ---- INPUT: держишь клавишу — первая точка сразу, пауза delay, дальше rate в секунду; по живым кольцам ----
        Page {
            id: inp
            k: 9
            searchAliases: "ввод"
            searchItems: [
                ["Repeat delay", delay, "keyboard key repeat задержка повтора клавиш"],
                ["Repeat rate", rate, "keyboard key repeat частота повтора клавиш"],
                ["Scroll speed", scrollSpeed, "touchpad mouse прокрутка скорость"],
                ["Pointer speed", pointerSpeed, "sensitivity mouse чувствительность мышь курсор"],
                ["Natural scroll", naturalScroll, "touchpad reverse прокрутка естественная"],
                ["Tap to click", tapToClick, "touchpad касание тачпад"],
                ["Off while typing", typingOff, "disable touchpad отключить тачпад при наборе"],
                ["Flat acceleration", flatAccel, "mouse pointer acceleration ускорение мыши"],
                ["Layout switch", layoutSwitch, "keyboard layout language раскладка клавиатура язык"]
            ]
            caption: "input · keyboard · touchpad"
            property int n: 0 // сколько «напечатано»; 0 — клавиша отпущена
            Timer {
                running: inp.visible && root.visible
                repeat: true
                interval: inp.n === 0 ? 700 : inp.n === 1 ? delay.v : 1000 / rate.v
                onTriggered: inp.n = (inp.n + 1) % 41
            }

            Row {
                spacing: 30
                Rectangle {
                    width: 110
                    height: 110
                    radius: 30
                    color: inp.n ? Theme.fg : Theme.s1
                    border { width: 1; color: Theme.s2 }
                    Num { anchors.centerIn: parent; text: "A"; font.pixelSize: 54; color: inp.n ? Theme.ink : Theme.fg }
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 16
                    Row {
                        spacing: 6
                        Repeater {
                            model: 40
                            Rectangle {
                                required property int index
                                width: 14
                                height: 14
                                radius: 7
                                color: index < inp.n ? Theme.fg : Theme.s2
                            }
                        }
                    }
                    Lb { text: `hold a key · first, ${delay.v} ms, then ${rate.v} a second` }
                }
            }
            Row {
                spacing: 40
                Dial { id: delay; label: "delay · ms"; from: 150; to: 600; step: 10; value: root.r.repeatDelay; onMoved: v => { root.r.repeatDelay = v; Rules.input(); } }
                Dial { id: rate; label: "rate · /s"; from: 10; to: 60; value: root.r.repeatRate; onMoved: v => { root.r.repeatRate = v; Rules.input(); } }
                Dial { id: scrollSpeed; label: "scroll · %"; from: 10; to: 100; step: 5; value: root.r.scroll; onMoved: v => { root.r.scroll = v; Rules.input(); } }
                Dial { id: pointerSpeed; label: "pointer"; from: -100; to: 100; step: 5; value: root.r.sens; onMoved: v => { root.r.sens = v; Rules.input(); } }
            }
            Row {
                spacing: 20
                Toggle { id: naturalScroll; text: "natural scroll"; on: root.r.natural; onFlip: { root.r.natural = !root.r.natural; Rules.input(); } }
                Toggle { id: tapToClick; text: "tap to click"; on: root.r.tap; onFlip: { root.r.tap = !root.r.tap; Rules.input(); } }
                Toggle { id: typingOff; text: "off while typing"; on: root.r.typingOff; onFlip: { root.r.typingOff = !root.r.typingOff; Rules.input(); } }
                Toggle { id: flatAccel; text: "flat accel"; on: root.r.flat; onFlip: { root.r.flat = !root.r.flat; Rules.input(); } }
            }
            Pick { id: layoutSwitch; label: "layout switch"; opts: Rules.switches.map(s => s[0]); cur: root.r.kbSwitch; onPicked: i => { root.r.kbSwitch = i; Rules.input(); } }
        }

        Page {
            k: 10
            searchAliases: "region language locale time timezone weather keyboard регион язык локаль время часовой пояс погода город раскладки"
            searchItems: region.searchItems
            caption: "region · time · weather · keyboard"
            RegionPrefs {
                id: region
                active: root.shown && parent.visible
                onSystemChangeFinished: if (root.shown) stage.forceActiveFocus()
            }
        }

        Page {
            k: 11
            searchAliases: "приложения"
            searchItems: appsPrefs.searchItems
            caption: "default apps"
            AppPrefs { id: appsPrefs; active: root.shown && parent.visible }
        }

        Page {
            k: 12
            searchAliases: "уведомления"
            searchItems: noticePrefs.searchItems
            caption: "notifications"
            NoticePrefs { id: noticePrefs; active: root.shown && parent.visible }
        }

        // ---- IDLE: шкала минут без ввода. Точки тускнеют на каждом событии: бодр → заперт → экран погас → спит.
        // Метки тянутся вдоль, правее 60 — never ----
        Page {
            k: 13
            searchAliases: "простой бездействие"
            searchItems: [
                ["Lock", lk, "timeout idle блокировка"],
                ["Screen off", dpms, "dpms display off экран выключение"],
                ["Sleep", zz, "timeout suspend сон"],
                Rules.canHibernate && ["Sleep into", sleepMode, "suspend hibernate режим сна гибернация"],
                ["Caffeine", caffeine, "stay awake inhibit keep screen on кофеин не засыпать"]
            ]
            caption: "idle · minutes without input · hypridle"

            Item {
                id: line
                width: 1000
                height: 300
                readonly property var at: [lk.v, dpms.v, zz.v]

                Repeater {
                    model: 61
                    Rectangle {
                        required property int index
                        readonly property int lvl: line.at.filter(m => m && m <= index).length
                        x: index * 15 - 4
                        y: 246
                        width: 8
                        height: 8
                        radius: 4
                        color: [Theme.fg, Theme.grey, Theme.mute, Theme.s3][lvl]
                    }
                }
                // never — пустое кольцо за шкалой
                Rectangle { x: 62 * 15 - 7; y: 243; width: 14; height: 14; radius: 7; color: "transparent"; border { width: 1; color: Theme.mute } }
                Repeater {
                    model: [0, 15, 30, 45, 60]
                    Lb { required property int modelData; x: modelData * 15 - width / 2; y: 272; text: modelData; px: 10 }
                }
                Lb { x: 62 * 15 - width / 2; y: 272; text: "never"; px: 10 }

                Mark { id: lk; row: 0; label: "lock"; value: root.r.lockAfter; onMoved: v => { root.r.lockAfter = v; Rules.idle(); } }
                Mark { id: dpms; row: 1; label: "screen off"; value: root.r.dpmsAfter; onMoved: v => { root.r.dpmsAfter = v; Rules.idle(); } }
                Mark { id: zz; row: 2; label: Rules.hibernateOn ? "sleep · hibernate" : "sleep"; value: root.r.sleepAfter; onMoved: v => { root.r.sleepAfter = v; Rules.idle(); } }
            }
            Row {
                spacing: 26
                Repeater {
                    model: [["awake", Theme.fg], ["locked", Theme.grey], ["dark", Theme.mute], ["asleep", Theme.s3]]
                    Row {
                        required property var modelData
                        spacing: 10
                        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 8; height: 8; radius: 4; color: parent.modelData[1] }
                        Lb { text: parent.modelData[0]; px: 10 }
                    }
                }
            }
            Row {
                spacing: 24
                Pick { id: sleepMode; label: "sleep into"; visible: Rules.canHibernate; opts: ["suspend", "hibernate"]; cur: root.r.hibernate ? 1 : 0; onPicked: i => { root.r.hibernate = i === 1; Rules.idle(); } }
                Toggle { id: caffeine; text: "caffeine"; on: Sys.caffeine; onFlip: Sys.caffeine = !Sys.caffeine }
            }
        }

        // ---- GITHUB: token + one-click home widget ----
        Page {
            id: github
            k: 14
            searchAliases: "github token contributions graph"
            searchItems: [
                ["GitHub token", () => ghToken.forceActiveFocus(), "github token contributions connect"],
                ["GitHub home widget", () => ghHome.forceActiveFocus(), "github graph home widget"]
            ]
            caption: `github · ${GitHub.ready ? "connected as " + GitHub.login : root.ghNote(GitHub.note)}`
                + ` · ${GitHub.fromEnv ? "environment token" : "token file"}`

            readonly property bool homeOn: root.list("widgets").includes("github")
            readonly property bool fits: (Theme.packWidgets(root.list("widgets")).find(c => c.id === "github")?.fits ?? false)

            Row {
                spacing: 40

                Column {
                    width: 720
                    spacing: 20

                    Row {
                        spacing: 24
                        Icon { anchors.verticalCenter: parent.verticalCenter; text: "\u{F09B}"; font.pixelSize: 64 }
                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            Lb { text: "github contributions"; px: 12 }
                            Num { text: GitHub.ready ? GitHub.total : "—"; font.pixelSize: 120 }
                            Lb { text: GitHub.ready ? "this year" : root.ghNote(GitHub.note); px: 12 }
                        }
                    }

                    Rectangle {
                        width: parent.width
                        height: 72
                        radius: Theme.corner(36)
                        color: Theme.s2
                        border { width: ghToken.activeFocus ? 1 : 0; color: Theme.fg }
                        Lb {
                            id: ghTokenL
                            x: 26
                            anchors.verticalCenter: parent.verticalCenter
                            text: "token"
                            color: ghToken.activeFocus ? Theme.fg : Theme.grey
                        }
                        TextInput {
                            id: ghToken
                            anchors { left: ghTokenL.right; leftMargin: 18; right: ghShow.left; rightMargin: 14; verticalCenter: parent.verticalCenter }
                            echoMode: TextInput.Password
                            activeFocusOnTab: true
                            font { family: Theme.ui; pixelSize: 24 }
                            color: Theme.fg
                            selectionColor: Theme.s3
                            clip: true
                            cursorDelegate: Rectangle {
                                width: 2
                                color: ghToken.activeFocus ? Theme.accent : "transparent"
                                Timer { running: ghToken.activeFocus; interval: 500; repeat: true; onTriggered: parent.opacity = 1 - parent.opacity }
                            }
                            Text {
                                visible: !ghToken.text
                                text: GitHub.token ? "saved · paste a new token to replace" : "ghp_… or github_pat_…"
                                font: ghToken.font
                                color: Theme.mute
                            }
                            Keys.onPressed: e => {
                                if (e.key === Qt.Key_Up || e.key === Qt.Key_Down) root.go(root.sel + (e.key === Qt.Key_Up ? -1 : 1));
                                else if (e.key === Qt.Key_Escape) stage.forceActiveFocus();
                                else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                                    root.connectGithub(ghToken.text);
                                    ghToken.text = "";
                                } else return;
                                e.accepted = true;
                            }
                        }
                        Lb {
                            id: ghShow
                            anchors { right: parent.right; rightMargin: 22; verticalCenter: parent.verticalCenter }
                            text: ghToken.echoMode === TextInput.Password ? "show" : "hide"
                            px: 9
                            color: ghShowHover.hovered ? Theme.fg : Theme.grey
                            TapHandler { onTapped: ghToken.echoMode = ghToken.echoMode === TextInput.Password ? TextInput.Normal : TextInput.Password }
                            HoverHandler { id: ghShowHover; cursorShape: Qt.PointingHandCursor }
                        }
                    }

                    Row {
                        spacing: 16
                        Act {
                            icon: "\u{F0C1}"
                            text: "connect & show"
                            onHit: {
                                root.connectGithub(ghToken.text);
                                ghToken.text = "";
                            }
                        }
                        Act {
                            icon: "\u{F0E2}"
                            text: "clear token"
                            onHit: {
                                GitHub.clearToken();
                                ghToken.text = "";
                            }
                        }
                        Toggle {
                            id: ghHome
                            width: 220
                            text: "home widget"
                            on: github.homeOn
                            onFlip: root.setWidget("github", !github.homeOn)
                        }
                    }

                    Row {
                        spacing: 24
                        Lb { text: "saved in ~/.config/glyph/github-token · 600"; px: 9 }
                        Lb {
                            text: "create a token"
                            px: 9
                            color: ghCreateHover.hovered ? Theme.fg : Theme.grey
                            TapHandler { onTapped: Qt.openUrlExternally("https://github.com/settings/tokens/new?description=glyph-rice&scopes=read:user") }
                            HoverHandler { id: ghCreateHover; cursorShape: Qt.PointingHandCursor }
                        }
                    }
                    Lb {
                        visible: github.homeOn && !github.fits
                        text: "home is full · drag the github tile in Home"
                        px: 10
                        color: Theme.accent
                    }
                }

                Column {
                    width: 300
                    spacing: 16
                    Lb { text: "one click"; px: 12; color: Theme.fg }
                    Lb {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: "Paste a token and connect: it is saved with mode 600 and the widget is added to Home."
                        px: 10
                    }
                    Lb { text: "private"; px: 12; color: Theme.fg }
                    Lb {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: "Private contributions show only if GitHub's profile setting includes them."
                        px: 10
                    }
                    Lb { text: "scopes"; px: 12; color: Theme.fg }
                    Lb {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: "A classic token with read:user is enough; fine-grained tokens work too."
                        px: 10
                    }
                }
            }
        }

        // ---- SHELL: знак райса и имя живого шелла; переключатель — приложение Rice ----
        Page {
            k: 15
            searchAliases: "оболочка"
            searchItems: [
                root.shells > 1 && ["Switch shell", switchShell, "rice сменить оболочку"],
                ["Reload", reloadShell, "quickshell перезагрузить обновить"]
            ]
            caption: "shell · quickshell"

            Row {
                spacing: 50
                Item {
                    width: 260
                    height: 260
                    Ring { anchors.fill: parent; n: 16; dot: 14; f: 1; animate: false }
                    Rectangle { anchors.centerIn: parent; width: 52; height: 52; radius: 26; color: Theme.fg }
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 18
                    Lb { text: "running now" }
                    Num { text: root.meta.name ?? "GLYPH"; font.pixelSize: 140 }
                    Lb { text: root.meta.tagline ?? "" }
                }
            }
            Row {
                spacing: 20
                Act {
                    visible: root.shells > 1
                    icon: "\u{F04E1}"
                    id: switchShell
                    text: "switch shell"
                    onHit: {
                        root.close();
                        Quickshell.execDetached(["qs", "-c", "rice"]);
                    }
                }
                Act { id: reloadShell; icon: "\u{F0450}"; text: "reload"; onHit: Quickshell.reload(false) }
            }
        }

        // плавающий призрак перетаскиваемого виджета (на z: 50 поверх сетки, OFF GRID и лотка; не участвует в раскладке Column)
        Rectangle {
            id: dragProxy
            readonly property int span: Theme.kinds[home.dragId] ?? 1
            readonly property bool round: root.rounds.includes(home.dragId)
            readonly property bool removing: home.dragMode === "remove"
            visible: home.dragging && root.sel === 0
            z: 50
            x: home.dragSceneX
            y: home.dragSceneY
            width: span * 168 + (span - 1) * 16
            height: 168
            scale: removing ? 0.92 : 1.03
            opacity: removing ? 0.55 : 0.94
            radius: round ? 84 : Theme.corner(168 * 0.18)
            color: Theme.s1
            border { width: 2; color: removing ? Theme.accent : Theme.fg }
            Behavior on scale { enabled: Rules.moving; NumberAnimation { duration: 120 } }
            Behavior on opacity { enabled: Rules.moving; NumberAnimation { duration: 120 } }
            Ring {
                visible: dragProxy.round
                anchors { fill: parent; margins: 10 }
                n: 40; dot: 4; f: 0.66
                on: Theme.fg
                off: Theme.s3
            }
            Column {
                anchors.centerIn: parent
                spacing: 10
                Icon {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: root.icons[home.dragId] ?? "?"
                    font.pixelSize: 44
                    color: dragProxy.removing ? Theme.accent : Theme.fg
                    layer.enabled: !dragProxy.removing
                    layer.effect: Dm { step: 3 }
                }
                Lb {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: dragProxy.removing ? "remove" : home.dragId
                    px: 10
                    color: dragProxy.removing ? Theme.accent : Theme.fg
                }
            }
        }
    }

    PrefsSearch {
        id: search
        sections: root.sections
        pages: Array.from(stage.children).filter(item => item.searchItems !== undefined)
        onPicked: entry => {
            root.go(entry.index);
            const target = entry.target;
            if (typeof target === "function") target();
            else if (target?.visible && target.enabled) target.forceActiveFocus();
        }
        onDismissed: stage.forceActiveFocus()
    }

    // раздел справа: виден только выбранный (Tab ходит лишь по видимым), появляется снизу вверх
    component Page: Column {
        required property int k
        property string caption
        property string searchAliases
        property var searchItems: []
        x: 800
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: visible ? 0 : 24
        visible: root.sel === k
        opacity: visible ? 1 : 0
        spacing: 28
        Behavior on opacity { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
        Behavior on anchors.verticalCenterOffset { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
        Lb { text: parent.caption }
    }

    // экран в миниатюре 16:10: обои (сетка точек, если включена) и бар; k — логический px экрана в px макета
    component Mini: Rectangle {
        id: mini
        property color barColor: Theme.surf("bar")
        readonly property real k: width / (Rules.mon.w ? Rules.mon.w / Rules.scale : Quickshell.screens[0]?.width ?? 1920)
        width: 760
        height: 475
        radius: 24
        color: Theme.bg
        border { width: 1; color: Theme.s3 }
        Image {
            visible: Theme.state.grid
            anchors { fill: parent; margins: 12 }
            fillMode: Image.Tile
            source: "data:image/svg+xml," + encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><circle cx="8" cy="8" r="1" fill="#${Theme.hex(Theme.s2)}"/></svg>`)
        }
        // бар у своего края: отступ 14 и толщина 64 — px макета, на экране они Theme.s логических
        Rectangle {
            readonly property real u: Theme.s * parent.k
            readonly property bool onTop: Theme.state.barAt === "top"
            x: 14 * u
            y: 14 * u
            width: onTop ? parent.width - 28 * u : 64 * u
            height: onTop ? 64 * u : parent.height - 28 * u
            radius: Theme.corner(Math.min(width, height) / 2)
            color: mini.barColor
            border { width: 1; color: Theme.rim("bar") }
            Behavior on color { ColorAnimation { duration: Theme.t } }
            Behavior on border.color { ColorAnimation { duration: Theme.t } }
        }
    }

    // пустая ячейка макета: 4 × 4 погасших точки
    component Dots: Grid {
        columns: 4
        padding: 30
        spacing: 28
        Repeater {
            model: 16
            Rectangle { width: 6; height: 6; radius: 3; color: Theme.s3 }
        }
    }

    // виджет в макете дома: круг или квадрат 40 (в масштабе), иконка точками, имя. Выбранный — белая обводка,
    // в фокусе — белый целиком. Во время перетаскивания другого виджета плавно уступает место или показывает вытеснение
    component Tile: Rectangle {
        id: tile
        required property var modelData // { id, row, col, span, fits }
        property real cell: 168
        property real gap: 16
        property bool inGrid: true
        readonly property bool isDragged: home.dragging && home.dragId === modelData.id
        readonly property var previewSlot: inGrid && home.dragging && !isDragged && home.dragPreview
            ? home.dragPreview.placed.find(p => p.id === modelData.id) ?? null
            : null
        readonly property bool willDisplace: inGrid && home.dragging && !isDragged
            && (home.dragPreview?.displaced?.includes(modelData.id) ?? false)
        readonly property bool on: home.activeId === modelData.id
        readonly property bool hot: on && grid.activeFocus && !home.dragging
        readonly property bool round: root.rounds.includes(modelData.id)

        width: modelData.span * cell + (modelData.span - 1) * gap
        height: cell
        radius: round ? cell / 2 : Theme.corner(cell * 0.18)
        opacity: isDragged ? (inGrid ? 0 : 0.25) : willDisplace ? 0.32 : 1
        color: hot ? Theme.fg : modelData.fits ? Theme.s1 : (tileHover.hovered ? Theme.fade(Theme.s2, 0.5) : "transparent")
        border {
            width: willDisplace || on || tileHover.hovered ? 2 : 1
            color: willDisplace ? Theme.accent : on || tileHover.hovered ? Theme.fg : modelData.fits ? Theme.s2 : Theme.s3
        }
        z: on ? 3 : 1
        Behavior on x { enabled: tile.inGrid && Rules.moving && !tile.isDragged; NumberAnimation { duration: 180; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
        Behavior on y { enabled: tile.inGrid && Rules.moving && !tile.isDragged; NumberAnimation { duration: 180; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
        Behavior on opacity { enabled: Rules.moving; NumberAnimation { duration: 140 } }
        Behavior on color { ColorAnimation { duration: Theme.t } }

        Ring {
            visible: tile.round && tile.cell > 100
            anchors { fill: parent; margins: 10 }
            n: 40
            dot: 4
            f: 0.66
            on: tile.hot ? Theme.ink : Theme.fg
            off: tile.hot ? Theme.fade(Theme.ink, 0.15) : Theme.s3
        }
        Column {
            anchors.centerIn: parent
            spacing: tile.cell > 100 ? 10 : 4
            Icon {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.icons[tile.modelData.id] ?? "?"
                font.pixelSize: tile.cell * (tile.cell > 100 ? 0.26 : 0.28)
                color: tile.willDisplace ? Theme.accent : tile.hot ? Theme.ink : tile.modelData.fits ? Theme.fg : Theme.grey
                layer.enabled: !tile.willDisplace
                layer.effect: Dm { step: tile.cell > 100 ? 3 : 2 }
            }
            Lb {
                anchors.horizontalCenter: parent.horizontalCenter
                text: tile.willDisplace ? "→ off" : tile.modelData.id
                px: tile.cell > 100 ? 10 : 8
                color: tile.willDisplace ? Theme.accent : tile.hot ? Theme.ink : Theme.grey
            }
        }
        HoverHandler { id: tileHover; cursorShape: drag.active ? Qt.ClosedHandCursor : Qt.OpenHandCursor }
        TapHandler { onTapped: home.select(tile.modelData.id) }
        DragHandler {
            id: drag
            target: null
            onActiveChanged: {
                if (active) {
                    if (tile.inGrid) {
                        const local = tile.mapFromItem(null, centroid.scenePosition.x, centroid.scenePosition.y);
                        home.startDrag(tile.modelData.id, "grid", centroid.scenePosition, local.x, local.y);
                    } else {
                        const fullW = tile.modelData.span * 168 + (tile.modelData.span - 1) * 16;
                        home.startDrag(tile.modelData.id, "off", centroid.scenePosition, fullW / 2, 84);
                    }
                } else {
                    Qt.callLater(home.endDrag);
                }
            }
            onActiveTranslationChanged: if (active) home.updateDrag(centroid.scenePosition)
        }
    }

    // метка простоя: ножка до шкалы, число Doto и имя. Тянуть вдоль шкалы, ←→ — по минуте; правее 60 — never (0).
    // Пока тянут — своё v, в rules.json и hypridle — на отпускании или через 400 мс тишины
    component Mark: Item {
        id: mk
        property int row
        property string label
        property int value
        property int v: value
        signal moved(int v)
        function put(m) {
            m = m > 60.5 ? 0 : Math.max(1, Math.round(m));
            if (m === v) return;
            v = m;
            wait.restart();
        }
        onValueChanged: if (!ma.pressed && !wait.running) v = value
        Timer { id: wait; interval: 400; onTriggered: if (!ma.pressed && mk.v !== mk.value) mk.moved(mk.v) }

        x: (v || 62) * 15
        y: row * 76
        width: 160
        height: 250 - y
        activeFocusOnTab: true
        Keys.onPressed: e => {
            if (e.key === Qt.Key_Left) put(v ? v - 1 : 60);
            else if (e.key === Qt.Key_Right) put(v ? v + 1 : 61);
            else return;
            e.accepted = true;
        }
        Behavior on x { NumberAnimation { duration: 120 } }

        Rectangle { width: 1; height: parent.height; color: mk.activeFocus || ma.pressed ? Theme.fg : Theme.mute }
        Column {
            x: 12
            Num { text: mk.v || "—"; font.pixelSize: 44 }
            Lb { topPadding: 6; text: mk.label; px: 10; color: mk.activeFocus ? Theme.fg : Theme.grey }
        }
        MouseArea {
            id: ma
            width: parent.width
            height: 76
            preventStealing: true
            cursorShape: Qt.SizeHorCursor
            onPressed: mk.forceActiveFocus()
            onPositionChanged: e => mk.put(mapToItem(line, e.x, 0).x / 15)
            onReleased: {
                wait.stop();
                if (mk.v !== mk.value) mk.moved(mk.v);
            }
        }
    }

    // кнопка: пилюля с иконкой в круге. Клик, ↵, пробел
    component Act: Rectangle {
        id: act
        property string icon
        property string text
        signal hit
        width: actL.implicitWidth + 110
        height: 64
        radius: Theme.corner(32)
        color: Theme.s2
        border { width: activeFocus ? 1 : 0; color: Theme.fg }
        activeFocusOnTab: true
        Keys.onPressed: e => {
            if (e.key !== Qt.Key_Return && e.key !== Qt.Key_Enter && e.key !== Qt.Key_Space) return;
            act.hit();
            e.accepted = true;
        }
        Rectangle {
            x: 6
            y: 6
            width: 52
            height: 52
            radius: 26
            color: Theme.s3
            Icon { anchors.centerIn: parent; text: act.icon; font.pixelSize: 22 }
        }
        Lb { id: actL; x: 76; anchors.verticalCenter: parent.verticalCenter; text: act.text; color: act.activeFocus ? Theme.fg : Theme.grey }
        TapHandler { onTapped: act.hit() }
    }
}
