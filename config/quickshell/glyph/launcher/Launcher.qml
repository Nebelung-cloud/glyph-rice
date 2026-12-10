import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.SystemTray
import Quickshell.Wayland
import qs
import qs.components

// лаунчер: тап Super или Super+Space. Панель 860 по центру, экран гаснет до 74%. Поиск-пилюля с красной кареткой,
// режимы чипами (Tab): apps / style / tray / calc. Без запроса — «recent» и все приложения сеткой по 6, справа алфавит.
// style — цвет, как scheme в caelestia: откуда (nothing, обои, палитра), под ним — тона обоев и варианты (tonal spot…) или палитры
// (catppuccin, rosé pine…), тема (Theme.styles, те же, что STYLE в настройках). Кружки — образцы, точка — что стоит,
// ↵ ставит и лаунчер не закрывает. При палитрах поиск — и по группе: «catppuccin».
// tray — фоновые приложения из трея (discord, telegram…): клик — их окно, наведение — их меню карточкой под кругом.
// Появляется как Charms и Clip: подъём на 24 и fade. Иконки — иконки темы точками в кругах; выбранная — белый круг
PanelWindow {
    id: root

    property int mode: 0
    property int sel: 0
    readonly property var modes: ["apps", "style", "tray", "calc"]
    readonly property string query: input.text
    property var uses: ({}) // id приложения → сколько раз открыли

    // иконка темы или путь из .desktop; нет её (или файла) — общий значок приложения, а не пустой круг
    function icon(name) { return Quickshell.iconPath(name || "application-x-executable", "application-x-executable"); }

    // на старте DesktopEntries добавляет записи по одной (~160 valuesChanged): биндинг пересобирал бы сетку на каждую —
    // секунды фриза. Собираем раз, когда список затих
    property var apps: []
    Timer {
        id: appsT
        interval: 300
        running: true
        onTriggered: root.apps = DesktopEntries.applications.values.filter(e => !e.noDisplay).map(e => ({
            id: e.id, name: e.name, src: root.icon(e.icon),
            extra: `${e.id} ${e.genericName} ${(e.keywords ?? []).join(" ")}`.toLowerCase(), run: () => e.execute()
        })).sort((a, b) => a.name.localeCompare(b.name))
    }
    Connections {
        target: DesktopEntries.applications
        function onValuesChanged() { appsT.restart(); }
    }
    // трей — только пока открыт режим tray: иначе каждое новое сообщение (счётчик в подсказке telegram) пересобирало бы
    // список. Имя — подсказка, у discord пустой title. Только меню (onlyMenu) — клик лаунчер не закрывает, меню и так под ним
    readonly property var tray: !visible || mode !== 2 ? [] : SystemTray.items.values.map(i => ({
        name: i.tooltipTitle || i.title || i.id, src: i.icon, extra: i.id.toLowerCase(), tray: i,
        keep: i.onlyMenu, run: () => i.onlyMenu || i.activate()
    }))

    // подпоследовательность: начало слова и подряд — выше. hl — индексы совпавших букв
    function match(s, q) {
        if (!q) return { score: 1, hl: [] };
        const l = s.toLowerCase(), hl = [], at = l.indexOf(q);
        if (at >= 0) { for (let k = 0; k < q.length; k++) hl.push(at + k); return { score: (at === 0 ? 100 : 50) - at, hl }; }
        let i = 0;
        for (const c of q) {
            i = l.indexOf(c, i);
            if (i < 0) return null;
            hl.push(i++);
        }
        return { score: 10, hl };
    }
    function filter(src, q) {
        const out = [];
        for (const it of src) {
            const m = match(it.name, q);
            if (m) out.push(Object.assign({}, it, { hl: m.hl, score: m.score }));
            else if (it.extra.includes(q)) out.push(Object.assign({}, it, { hl: [], score: 1 }));
        }
        return out.sort((a, b) => b.score - a.score || (uses[b.id] ?? 0) - (uses[a.id] ?? 0));
    }

    // блоки: { head, sub, items }; каждой ячейке — row/col, по ним ходят стрелки
    readonly property var blocks: {
        const q = query.trim().toLowerCase();
        let b;
        if (mode === 1) b = (root.visible ? Theme.buildStyles() : []).map(x => ({ head: x.head, items: filter(x.items.map(it => Object.assign({ extra: "", keep: true }, it)), q) })).filter(x => x.items.length);
        else if (mode === 3) b = [];
        else if (mode === 2) b = [{ head: "tray", sub: String(tray.length), items: filter(tray, q) }];
        else if (q) {
            const r = filter(apps, q);
            b = [{ head: "results", sub: String(r.length), items: r }];
        } else {
            const recent = apps.filter(a => uses[a.id]).sort((a, b) => uses[b.id] - uses[a.id]).slice(0, 6);
            b = (recent.length ? [{ head: "recent", items: recent }] : []).concat([{ head: "all apps", sub: String(apps.length), all: true, items: apps }]);
        }
        let row = 0, k = 0;
        for (const x of b) {
            x.items = x.items.map((it, i) => Object.assign({}, it, { row: row + Math.floor(i / 6), col: i % 6, k: k++ }));
            row += Math.ceil(x.items.length / 6);
        }
        return b;
    }
    readonly property var flat: blocks.reduce((a, x) => a.concat(x.items), [])
    readonly property var cur: flat[sel] ?? null

    property bool shown: false
    property real t: shown ? 1 : 0
    Behavior on t { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }

    function open() {
        input.text = "";
        menuOpen = false;
        mode = 0;
        sel = 0;
        flick.contentY = 0;
        shown = true;
        input.forceActiveFocus();
    }
    function close() { menuOpen = false; shown = false; }
    function toggle() { shown ? close() : open(); }
    function move(dr, dc) {
        if (!flat.length) return;
        if (dc) return sel = (sel + dc + flat.length) % flat.length;
        const c = cur, row = flat.filter(x => x.row === c.row + dr);
        if (row.length) sel = row.reduce((a, x) => Math.abs(x.col - c.col) < Math.abs(a.col - c.col) ? x : a).k;
    }
    function launch() {
        if (!shown) return; // гаснет Theme.t и ещё ловит клики: второй клик двойного — второе окно
        if (mode === 3) {
            if (calcOut) Quickshell.execDetached(["wl-copy", "--", calcOut]);
            return close();
        }
        const it = cur;
        if (!it) return;
        if (it.keep) return it.run();
        close();
        if (it.id) {
            uses = Object.assign({}, uses, { [it.id]: (uses[it.id] ?? 0) + 1 });
            usesFile.setText(JSON.stringify(uses));
        }
        it.run();
    }

    FileView {
        id: usesFile
        path: Quickshell.statePath("launcher-uses.json")
        printErrors: false
        onLoaded: try { root.uses = JSON.parse(text()); } catch (e) {}
    }

    property string calcOut: ""
    Process { id: calc; stdout: StdioCollector { onStreamFinished: root.calcOut = text.trim() } }
    onQueryChanged: {
        sel = 0;
        if (mode === 3 && query.trim()) calc.exec(["qalc", "-t", query]); // exec гасит прошлый расчёт
        else calcOut = "";
    }
    onModeChanged: { sel = 0; flick.contentY = 0; menuOpen = false; if (mode === 3) queryChanged(); }
    // список сжался без нового запроса (приложение ушло из трея) — курсор за концом, cur пустой
    onFlatChanged: sel = Math.max(0, Math.min(sel, flat.length - 1))

    onVisibleChanged: if (visible) input.forceActiveFocus()

    visible: t > 0
    anchors { left: true; right: true; top: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "glyph-launcher"

    Rectangle {
        anchors.fill: parent
        color: Theme.isGlass("panels") ? Theme.fade(Theme.bg, 0.42) : Theme.scrim
        opacity: root.t
        MouseArea { anchors.fill: parent; onClicked: root.close() }
    }

    GlassWall {
        id: panelGlass
        active: Theme.isGlass("panels") && root.visible
        screenName: root.screen?.name ?? ""
        screenW: stage.width
        screenH: stage.height
    }

    Stage {
        id: stage

        Rectangle {
            id: panel
            x: (stage.width - width) / 2
            y: 140 + 24 * (1 - root.t)
            width: 860
            height: Math.min(stage.height - 280, 30 + 66 + 20 + body.height + 34)
            opacity: root.t
            radius: Theme.corner(44)
            color: panelGlass.ready ? "transparent" : Theme.surf("panels", false)
            border { width: panelGlass.ready ? 0 : 1; color: Theme.rim("panels") }
            Glass { wall: panelGlass; part: "panels"; rad: panel.radius; rx: panel.x; ry: panel.y; sw: stage.width; sh: stage.height }
            MouseArea { anchors.fill: parent }

            // поиск: пилюля, красная каретка, чипы режимов
            Rectangle {
                id: search
                x: 34
                y: 30
                width: parent.width - 68
                height: 66
                radius: Theme.corner(33)
                color: Theme.tile("panels")

                Icon { id: lens; x: 24; anchors.verticalCenter: parent.verticalCenter; text: "\u{F0349}"; color: Theme.grey; font.pixelSize: 22 }
                TextInput {
                    id: input
                    anchors { left: lens.right; leftMargin: 16; right: chips.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    font { family: Theme.ui; pixelSize: 22 }
                    color: Theme.fg
                    selectionColor: Theme.s3
                    clip: true
                    cursorDelegate: Rectangle {
                        width: 2
                        color: Theme.accent
                        Timer { running: input.activeFocus; interval: 500; repeat: true; onTriggered: parent.opacity = 1 - parent.opacity }
                    }
                    Text {
                        visible: !input.text
                        x: 6
                        text: ["Search apps", "Color from nothing, the wallpaper or a palette", "Apps running in the background", "2 + 2, 20 usd to eur…"][root.mode]
                        font: input.font
                        color: Theme.mute
                    }
                    Keys.onPressed: e => {
                        if (e.key === Qt.Key_Escape) root.close();
                        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) root.launch();
                        else if (e.key === Qt.Key_Tab) root.mode = (root.mode + 1) % 4;
                        else if (e.key === Qt.Key_Backtab) root.mode = (root.mode + 3) % 4;
                        else if (e.key === Qt.Key_Down) root.move(1, 0);
                        else if (e.key === Qt.Key_Up) root.move(-1, 0);
                        else if (e.key === Qt.Key_Right && (!input.text || input.cursorPosition === input.text.length) && root.flat.length) root.move(0, 1);
                        else if (e.key === Qt.Key_Left && (!input.text || input.cursorPosition === 0) && root.flat.length) root.move(0, -1);
                        else return;
                        e.accepted = true;
                    }
                }
                Row {
                    id: chips
                    anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    spacing: 6
                    Repeater {
                        model: root.modes
                        Rectangle {
                            required property string modelData
                            required property int index
                            width: chip.width + 32
                            height: chip.height + 20
                            radius: height / 2
                            color: root.mode === index ? Theme.fg : "transparent"
                            Lb { id: chip; anchors.centerIn: parent; text: parent.modelData; px: 11; color: root.mode === parent.index ? Theme.ink : Theme.grey }
                            TapHandler { onTapped: { root.mode = parent.index; input.forceActiveFocus(); } }
                        }
                    }
                }
            }

            Flickable {
                id: flick
                anchors { left: parent.left; right: parent.right; top: search.bottom; bottom: parent.bottom; topMargin: 20; leftMargin: 34; rightMargin: 34; bottomMargin: 34 }
                contentHeight: body.height
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                function ensure(y, h) {
                    if (y < contentY) contentY = Math.max(0, y);
                    else if (y + h > contentY + height) contentY = y + h - height;
                }

                Column {
                    id: body
                    width: flick.width

                    // calc: ответ крупно, Enter — скопировать
                    Column {
                        visible: root.mode === 3
                        topPadding: 10
                        spacing: 10
                        Lb { text: root.calcOut ? "↵ copy" : "qalc" }
                        Num { width: body.width; elide: Text.ElideRight; text: root.calcOut || "—"; font.pixelSize: 96 }
                    }

                    // по индексу, а не по массиву: новый blocks (буква в поиске, запуск, recent) не пересоздаёт ~160 ячеек
                    // с иконками и слоями — им только меняются данные
                    Repeater {
                        id: blockRep
                        model: root.blocks.length

                        Column {
                            id: block
                            required property int index
                            readonly property var modelData: root.blocks[index] ?? ({ head: "", items: [] })
                            readonly property Item g: grid
                            width: body.width
                            topPadding: index ? 30 : 10 // +20 у flick сверху: прокрученное режется с зазором под поиском

                            Row {
                                spacing: 14
                                bottomPadding: 18
                                // группа букв Doto: какие буквы сейчас в окне
                                Num { visible: !!block.modelData.all; anchors.baseline: blab.baseline; text: root.range; font.pixelSize: 34 }
                                Lb { id: blab; text: block.modelData.head + (block.modelData.sub ? ` · ${block.modelData.sub}` : "") }
                            }
                            Grid {
                                id: grid
                                columns: 6
                                rowSpacing: 22
                                Repeater {
                                    model: block.modelData.items.length
                                    Cell { items: block.modelData.items; gy: block.y + grid.y }
                                }
                            }
                        }
                    }
                }
            }

            // алфавит справа: буквы в окне — белые, клик — к первой на эту букву
            Column {
                visible: root.mode === 0 && !root.query && !!root.allGrid
                anchors { right: parent.right; rightMargin: 12; top: parent.top; topMargin: 130 }
                spacing: 3
                Repeater {
                    model: [..."ABCDEFGHIJKLMNOPQRSTUVWXYZ"]
                    Text {
                        required property string modelData
                        width: 12
                        horizontalAlignment: Text.AlignHCenter
                        text: modelData
                        font { family: Theme.mono; pixelSize: 10 }
                        color: root.range.includes(modelData) ? Theme.fg : Theme.mute
                        TapHandler { onTapped: root.jump(parent.modelData) }
                    }
                }
            }
        }

        // меню приложения из трея: под его кругом, по ширине — в пределах панели; вниз вылезает за панель, как поповер
        Rectangle {
            id: menu
            property real mt: root.menuOpen && root.mode === 2 ? 1 : 0
            readonly property real below: (root.peek?.y ?? 0) + 14
            readonly property real above: (root.peek?.top ?? 0) - 14
            readonly property bool opensAbove: list.height + 20 > stage.height - below - 8 && above - 8 > stage.height - below - 8
            Behavior on mt { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
            visible: mt > 0 && height > 20 && (rows.count > 0 || root.sub.length > 0)
            x: Math.max(panel.x + 20, Math.min(panel.x + panel.width - width - 20, (root.peek?.x ?? 0) - width / 2))
            y: opensAbove ? above - height - 12 * (1 - mt) : below + 12 * (1 - mt)
            width: 320
            height: Math.max(0, Math.min(list.height + 20, (opensAbove ? above : stage.height - below) - 8))
            Behavior on x { enabled: menu.visible; NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
            Behavior on height { enabled: menu.visible; NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
            opacity: root.t * mt
            radius: Theme.corner(28)
            color: panelGlass.ready ? "transparent" : Theme.isGlass("panels") ? Theme.surf("panels", false) : Theme.s2
            border { width: panelGlass.ready ? 0 : 1; color: Theme.isGlass("panels") ? Theme.rim("panels") : Theme.s3 }
            Glass { wall: panelGlass; part: "panels"; rad: menu.radius; rx: menu.x; ry: menu.y; sw: stage.width; sh: stage.height }
            clip: true
            MouseArea { anchors.fill: parent } // мимо пунктов — не в затемнение, оно закрыло бы лаунчер
            HoverHandler { id: menuHov }
            // Корневой opener держит DBusMenu и его пункты живыми, пока второй opener показывает подменю.
            QsMenuOpener { id: opener; menu: menu.mt > 0 ? root.peek?.tray?.menu ?? null : null }
            QsMenuOpener { id: subOpener; menu: opener.menu && root.sub.length ? root.sub[root.sub.length - 1] : null }

            Flickable {
                id: menuList
                anchors { fill: parent; margins: 10 }
                clip: true
                contentHeight: list.height
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.VerticalFlick
            }
            Column {
                id: list
                parent: menuList.contentItem
                width: menuList.width

                Item {
                    visible: root.sub.length > 0
                    width: list.width
                    height: 40
                    Rectangle { anchors.fill: parent; radius: Theme.corner(20); color: backHov.hovered ? Theme.s3 : "transparent" }
                    Icon { x: 12; anchors.verticalCenter: parent.verticalCenter; text: "\u{F0141}"; color: Theme.grey }
                    Lb { x: 38; anchors.verticalCenter: parent.verticalCenter; text: "back"; px: 11 }
                    HoverHandler { id: backHov; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: root.sub = root.sub.slice(0, -1) }
                }
                Repeater {
                    id: rows
                    model: subOpener.menu ? subOpener.children : opener.children
                    Item {
                        id: row
                        required property QsMenuEntry modelData
                        readonly property bool sep: modelData.isSeparator
                        readonly property bool on: modelData.checkState === Qt.Checked
                        width: list.width
                        height: sep ? 13 : 40
                        Rectangle { visible: row.sep; anchors.centerIn: parent; width: parent.width - 28; height: 1; color: Theme.s3 }
                        Rectangle { visible: !row.sep; anchors.fill: parent; radius: Theme.corner(20); color: rowHov.hovered && row.modelData.enabled ? Theme.s3 : "transparent" }
                        Text {
                            visible: !row.sep
                            anchors { left: parent.left; leftMargin: 16; right: parent.right; rightMargin: 40; verticalCenter: parent.verticalCenter }
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            text: row.modelData.text
                            font { family: Theme.ui; pixelSize: 15 }
                            color: row.modelData.enabled ? Theme.fg : Theme.mute
                        }
                        // справа: подменю — шеврон; галочка или радио — точка, отмечен — белая, нет — кольцо
                        Icon {
                            visible: row.modelData.hasChildren
                            anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                            text: "\u{F0142}"
                            color: Theme.grey
                        }
                        Rectangle {
                            visible: row.modelData.buttonType !== QsMenuButtonType.None && !row.modelData.hasChildren
                            anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
                            width: 12
                            height: 12
                            radius: 6
                            color: row.on ? Theme.fg : "transparent"
                            border { width: 1.5; color: row.on ? Theme.fg : Theme.mute }
                        }
                        HoverHandler { id: rowHov; enabled: !row.sep; cursorShape: row.modelData.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor }
                        TapHandler {
                            enabled: !row.sep && row.modelData.enabled
                            onTapped: {
                                if (row.modelData.hasChildren) return root.sub = root.sub.concat([row.modelData]);
                                row.modelData.triggered();
                                root.close();
                            }
                        }
                    }
                }
            }
        }
    }

    // буквы всех приложений, чьи ряды сейчас видны: «A–F»
    readonly property var allItems: blocks.find(b => b.all)?.items ?? []
    readonly property Item allGrid: { const i = blocks.findIndex(b => b.all); return blockRep.count > i && i >= 0 ? blockRep.itemAt(i)?.g ?? null : null; }
    readonly property string range: {
        if (!allGrid || !allItems.length) return "";
        const top = allGrid.mapToItem(body, 0, 0).y, rh = 88 + 10 + 20 + 22; // круг, отступ, подпись, зазор
        const r0 = Math.max(0, Math.floor((flick.contentY - top) / rh)), r1 = Math.floor((flick.contentY + flick.height - top) / rh);
        const seen = allItems.slice(r0 * 6, (r1 + 1) * 6).map(a => a.name[0].toUpperCase());
        return seen.length ? seen[0] === seen[seen.length - 1] ? seen[0] : `${seen[0]}–${seen[seen.length - 1]}` : "";
    }
    function jump(l) {
        const i = allItems.findIndex(a => a.name[0].toUpperCase() >= l);
        if (i < 0) return;
        sel = allItems[i].k;
        flick.contentY = Math.min(Math.max(0, flick.contentHeight - flick.height), allGrid.mapToItem(body, 0, 0).y + Math.floor(i / 6) * (88 + 10 + 20 + 22));
    }

    // ---- меню приложения из трея: навёл на круг — карточка под ним с пунктами его меню, как трей в баре caelestia.
    // Подменю — на месте списка, сверху «back»; пункт — сделать и закрыть лаунчер. Ушёл и с круга, и с карточки — гаснет.
    // ponytail: меню только мышью; стрелками в него — если попросят ----
    property Item hotCell: null // круг под курсором
    property var peek: null // { tray, x, y }: чьё меню и где низ его ячейки; держится, пока карточка гаснет
    property var sub: [] // открытые подменю, на экране — последнее
    onSubChanged: menuList.contentY = 0
    property bool menuOpen: false
    readonly property bool menuHot: !!hotCell || menuHov.hovered
    onMenuHotChanged: if (!menuHot) menuT.restart()
    Timer { id: menuT; interval: 300; onTriggered: if (!root.menuHot) root.menuOpen = false }
    function hover(cell) {
        const p = cell.mapToItem(stage, cell.width / 2, cell.height);
        if (!menuOpen || peek?.tray !== cell.modelData.tray) sub = [];
        peek = { tray: cell.modelData.tray, x: p.x, y: p.y, top: cell.mapToItem(stage, 0, 0).y };
        hotCell = cell;
        sel = cell.modelData.k;
        menuOpen = true;
    }

    // приложение: круг 88 с глифом или иконкой точками, подпись — совпавшие буквы белые
    component Cell: Column {
        id: cell
        required property int index
        property var items: []
        readonly property var modelData: items[index] ?? ({ name: "", hl: [] })
        readonly property bool on: root.sel === modelData.k
        // окно layer-shell Quickshell пересоздаёт на каждое открытие, и Image грузит текстуру даже скрытым: 160 иконок —
        // ~60 мс первого кадра. Вне прокрутки (с запасом в ряд) ячейка пустая и без иконки, высоту держит сама
        property real gy // y сетки в body
        readonly property bool near: gy + y < flick.contentY + flick.height + 140 && gy + y + height > flick.contentY - 140
        width: body.width / 6
        height: 88 + spacing + label.implicitHeight
        spacing: 10
        onOnChanged: if (on) flick.ensure(mapToItem(body, 0, 0).y - 8, height + 8) // 8 — кольцо образца над кругом
        HoverHandler {
            enabled: root.mode === 2
            onHoveredChanged: if (hovered) root.hover(cell); else if (root.hotCell === cell) root.hotCell = null
        }

        Rectangle {
            id: disc
            visible: cell.near
            anchors.horizontalCenter: parent.horizontalCenter
            width: 88
            height: 88
            radius: 44
            color: cell.modelData.fill ?? (cell.on ? Theme.fg : Theme.tile("panels"))
            border { width: cell.modelData.fill ? 1 : 0; color: Theme.s3 } // чёрный образец на панели
            // образец под курсором — кольцо вокруг: залить белым — пропал бы цвет. dot — акцент палитры, что стоит сейчас — точка
            Rectangle { visible: cell.on && !!cell.modelData.fill; anchors.centerIn: parent; width: 104; height: 104; radius: 52; color: "transparent"; border { width: 2; color: Theme.fg } }
            Rectangle { id: inner; visible: !!cell.modelData.dot; anchors.centerIn: parent; width: 40; height: 40; radius: 20; color: cell.modelData.dot ?? "transparent" }
            Rectangle { visible: !!cell.modelData.now; anchors.centerIn: parent; width: 14; height: 14; radius: 7; color: Theme.on(inner.visible ? inner.color : disc.color) }
            Image {
                anchors.centerIn: parent
                visible: status === Image.Ready
                width: 44
                height: 44
                source: cell.near ? cell.modelData.src ?? "" : ""
                sourceSize: Qt.size(44, 44)
                asynchronous: true
                retainWhileLoading: true // ячейке сменили приложение — старая иконка, пока грузится новая
                layer.enabled: cell.near // слой рисует свой Image и скрытым
                layer.effect: Dm { step: 2.5 }
            }
            TapHandler { onTapped: { root.sel = cell.modelData.k; root.launch(); } }
            HoverHandler { cursorShape: Qt.PointingHandCursor }
        }
        Text {
            id: label
            visible: cell.near
            width: parent.width - 8
            anchors.horizontalCenter: parent.horizontalCenter
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            textFormat: Text.StyledText
            readonly property var hl: cell.modelData.hl ?? []
            text: [...cell.modelData.name].map((c, i) => {
                const e = c === "<" ? "&lt;" : c === "&" ? "&amp;" : c;
                return hl.includes(i) ? `<font color="${Theme.fg}">${e}</font>` : e;
            }).join("")
            font { family: Theme.ui; pixelSize: 14 }
            color: cell.on ? Theme.fg : Theme.grey
        }
    }
}
