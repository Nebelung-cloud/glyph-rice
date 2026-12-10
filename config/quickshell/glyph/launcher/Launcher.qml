import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.SystemTray
import Quickshell.Wayland
import qs
import qs.components

// лаунчер: тап Super или Super+Space. Панель 860 по центру, экран гаснет до 74%. Поиск-пилюля с красной кареткой,
// режимы чипами (Tab): apps / style / tray / calc. Без запроса — «recent» и все приложения виртуализированным ListView по 6 в ряд.
// Иконки резолвятся лениво и кэшируются; в обычном просмотре используется PlainText без HTML-парсера StyledText
PanelWindow {
    id: root

    property int mode: 0
    property int sel: 0
    readonly property var modes: ["apps", "style", "tray", "calc"]
    readonly property string query: input.text
    property var uses: ({}) // id приложения → сколько раз открыли

    // ленивый мемоизированный резолв иконок только для видимых ячеек (вместо ~200 синхронных iconPath на старте)
    property var _iconCache: ({})
    function icon(name) {
        const key = name || "application-x-executable";
        const hit = _iconCache[key];
        if (hit !== undefined) return hit;
        const p = Quickshell.iconPath(key, "application-x-executable");
        _iconCache[key] = p;
        return p;
    }

    property var apps: []
    property bool appsDirty: true
    function rebuildApps() {
        appsDirty = false;
        apps = DesktopEntries.applications.values.filter(e => !e.noDisplay).map(e => {
            const name = e.name || e.id || "";
            return {
                id: e.id, name, nameLower: name.toLowerCase(), iconName: e.icon,
                extra: `${e.id} ${e.genericName} ${(e.keywords ?? []).join(" ")}`.toLowerCase(),
                run: () => e.execute()
            };
        }).sort((a, b) => a.name.localeCompare(b.name));
    }
    Timer {
        id: appsT
        interval: 200
        onTriggered: if (root.visible) root.rebuildApps(); else root.appsDirty = true
    }
    Connections {
        target: DesktopEntries.applications
        function onValuesChanged() { root.appsDirty = true; if (root.visible) appsT.restart(); }
    }

    // трей — только пока открыт режим tray
    readonly property var tray: !visible || mode !== 2 ? [] : SystemTray.items.values.map(i => {
        const name = i.tooltipTitle || i.title || i.id || "";
        return { name, nameLower: name.toLowerCase(), src: i.icon, extra: i.id.toLowerCase(), tray: i, keep: i.onlyMenu, run: () => i.onlyMenu || i.activate() };
    })

    // подпоследовательность: начало слова и подряд — выше. hl — индексы совпавших букв
    function match(l, q) {
        if (!q) return { score: 1, hl: [] };
        const hl = [], at = l.indexOf(q);
        if (at >= 0) { for (let k = 0; k < q.length; k++) hl.push(at + k); return { score: (at === 0 ? 100 : 50) - at, hl }; }
        let i = 0;
        for (let c = 0; c < q.length; c++) {
            i = l.indexOf(q[c], i);
            if (i < 0) return null;
            hl.push(i++);
        }
        return { score: 10, hl };
    }
    function filter(src, q) {
        const out = [];
        for (const it of src) {
            const l = it.nameLower ?? (it.name || "").toLowerCase();
            const m = match(l, q);
            if (m) out.push(Object.assign({}, it, { hl: m.hl, score: m.score }));
            else if (it.extra && it.extra.includes(q)) out.push(Object.assign({}, it, { hl: [], score: 1 }));
        }
        return out.sort((a, b) => b.score - a.score || (uses[b.id] ?? 0) - (uses[a.id] ?? 0));
    }

    // блоки и виртуализированные строки (заголовки + ряды по 6 ячеек) для ListView
    readonly property var layoutData: {
        if (!visible) return { rows: [], flat: [], allItems: [], allStartRow: -1, rowToModel: {} };
        const q = query.trim().toLowerCase();
        let b;
        if (mode === 1) {
            b = Theme.buildStyles().map(x => ({
                head: x.head,
                items: filter(x.items.map(it => Object.assign({ extra: "", keep: true, nameLower: (it.name || "").toLowerCase() }, it)), q)
            })).filter(x => x.items.length);
        } else if (mode === 3) {
            b = [];
        } else if (mode === 2) {
            b = [{ head: "tray", sub: String(tray.length), items: filter(tray, q) }];
        } else if (q) {
            const r = filter(apps, q);
            b = [{ head: "results", sub: String(r.length), items: r }];
        } else {
            const recent = apps.filter(a => uses[a.id]).sort((a, b) => uses[b.id] - uses[a.id]).slice(0, 6);
            b = (recent.length ? [{ head: "recent", items: recent }] : []).concat([{ head: "all apps", sub: String(apps.length), all: true, items: apps }]);
        }

        const rows = [], flat = [], rowToModel = {};
        let row = 0, k = 0, allItems = [], allStartRow = -1, totalH = 0;
        for (let bi = 0; bi < b.length; bi++) {
            const blk = b[bi];
            const headTop = bi ? 26 : 6;
            rows.push({ kind: "head", head: blk.head, sub: blk.sub || "", all: !!blk.all, topPad: headTop });
            totalH += headTop + 44;
            if (blk.all) allStartRow = rows.length;
            const items = blk.items;
            for (let i = 0; i < items.length; i += 6) {
                const slice = [];
                for (let j = 0; j < 6 && i + j < items.length; j++) {
                    const entry = Object.assign({}, items[i + j], { row, col: j, k: k++ });
                    slice.push(entry);
                    flat.push(entry);
                    if (blk.all) allItems.push(entry);
                }
                rowToModel[row] = rows.length;
                rows.push({ kind: "row", items: slice, row, isAll: !!blk.all });
                totalH += 140;
                row++;
            }
        }
        return { rows, flat, allItems, allStartRow, rowToModel, totalH };
    }
    readonly property var flat: layoutData.flat
    readonly property var cur: flat[sel] ?? null
    readonly property var allItems: layoutData.allItems

    property bool shown: false
    property real t: shown ? 1 : 0
    Behavior on t { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }

    function open() {
        if (appsDirty || !apps.length) rebuildApps();
        input.text = "";
        menuOpen = false;
        mode = 0;
        sel = 0;
        listView.contentY = 0;
        shown = true;
        input.forceActiveFocus();
    }
    function close() { menuOpen = false; shown = false; }
    function toggle() { shown ? close() : open(); }
    function move(dr, dc) {
        if (!flat.length) return;
        if (dc) { sel = (sel + dc + flat.length) % flat.length; return; }
        const c = cur;
        if (!c) return;
        const targetRow = c.row + dr;
        const mIdx = layoutData.rowToModel[targetRow];
        if (mIdx === undefined) return;
        const items = layoutData.rows[mIdx]?.items;
        if (!items?.length) return;
        let best = items[0];
        for (const x of items) if (Math.abs(x.col - c.col) < Math.abs(best.col - c.col)) best = x;
        sel = best.k;
    }
    function launch() {
        if (!shown) return;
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
        blockLoading: true
        atomicWrites: true
        printErrors: false
        onLoaded: try { root.uses = JSON.parse(text()); } catch (e) {}
    }

    property string calcOut: ""
    Process { id: calc; stdout: StdioCollector { onStreamFinished: root.calcOut = text.trim() } }
    Timer {
        id: calcT
        interval: 120
        onTriggered: if (root.mode === 3 && root.query.trim()) calc.exec(["qalc", "-t", root.query])
    }
    onQueryChanged: {
        sel = 0;
        if (mode === 3 && query.trim()) calcT.restart();
        else { calcT.stop(); calcOut = ""; }
    }
    onModeChanged: {
        sel = 0;
        listView.contentY = 0;
        menuOpen = false;
        calcT.stop();
        if (mode === 3 && query.trim()) calcT.restart();
        else calcOut = "";
    }
    onFlatChanged: sel = Math.max(0, Math.min(sel, flat.length - 1))
    onSelChanged: {
        const c = cur;
        if (!c) return;
        const mIdx = layoutData.rowToModel[c.row];
        if (mIdx !== undefined) listView.positionViewAtIndex(mIdx, ListView.Contain);
    }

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
            height: Math.min(stage.height - 280, 30 + 66 + 20 + (root.mode === 3 ? calcBox.height : Math.max(180, root.layoutData.totalH)) + 34)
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

            // calc: ответ крупно, Enter — скопировать
            Column {
                id: calcBox
                visible: root.mode === 3
                anchors { left: parent.left; right: parent.right; top: search.bottom; topMargin: 30; leftMargin: 34; rightMargin: 34 }
                spacing: 10
                Lb { text: root.calcOut ? "↵ copy" : "qalc" }
                Num { width: parent.width; elide: Text.ElideRight; text: root.calcOut || "—"; font.pixelSize: 96 }
            }

            // виртуализированный список заголовков и рядов по 6 ячеек (~30 видимых ячеек вместо 200+)
            ListView {
                id: listView
                visible: root.mode !== 3
                anchors { left: parent.left; right: parent.right; top: search.bottom; bottom: parent.bottom; topMargin: 20; leftMargin: 34; rightMargin: 34; bottomMargin: 34 }
                clip: true
                cacheBuffer: 280
                boundsBehavior: Flickable.StopAtBounds
                model: root.layoutData.rows
                delegate: Item {
                    id: rowDel
                    required property var modelData
                    required property int index
                    width: listView.width
                    height: modelData.kind === "head" ? modelData.topPad + 44 : 140

                    Row {
                        visible: rowDel.modelData.kind === "head"
                        y: rowDel.modelData.topPad ?? 0
                        spacing: 14
                        Num { visible: !!rowDel.modelData.all; anchors.baseline: blab.baseline; text: root.range; font.pixelSize: 34 }
                        Lb { id: blab; text: (rowDel.modelData.head ?? "") + (rowDel.modelData.sub ? ` · ${rowDel.modelData.sub}` : "") }
                    }

                    Row {
                        visible: rowDel.modelData.kind === "row"
                        width: parent.width
                        Repeater {
                            model: rowDel.modelData.kind === "row" ? rowDel.modelData.items : []
                            Cell {}
                        }
                    }
                }
            }

            // алфавит справа: буквы в окне — белые, клик — к первой на эту букву
            Column {
                visible: root.mode === 0 && !root.query && root.allItems.length > 0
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

        // меню приложения из трея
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
            MouseArea { anchors.fill: parent }
            HoverHandler { id: menuHov }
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

    // буквы всех приложений, чьи ряды сейчас видны: «A–F» (O(1) без slice/map 30 строк на каждый пиксель скролла)
    readonly property string range: {
        const items = allItems;
        if (!items.length || layoutData.allStartRow < 0) return "";
        const idx0 = listView.indexAt(10, listView.contentY + 10);
        const idx1 = listView.indexAt(10, listView.contentY + Math.max(10, listView.height - 10));
        const r0 = Math.max(0, (idx0 >= 0 ? idx0 : layoutData.allStartRow) - layoutData.allStartRow);
        const r1 = Math.max(r0, (idx1 >= 0 ? idx1 : layoutData.rows.length - 1) - layoutData.allStartRow);
        const first = items[Math.min(items.length - 1, r0 * 6)];
        const last = items[Math.min(items.length - 1, (r1 + 1) * 6 - 1)];
        const a = (first?.name?.[0] ?? "").toUpperCase();
        const b = (last?.name?.[0] ?? "").toUpperCase();
        return a ? (a === b || !b ? a : `${a}–${b}`) : "";
    }
    function jump(l) {
        const i = allItems.findIndex(a => (a.name?.[0] ?? "").toUpperCase() >= l);
        if (i < 0) return;
        sel = allItems[i].k;
        const mIdx = layoutData.rowToModel[allItems[i].row];
        if (mIdx !== undefined) listView.positionViewAtIndex(mIdx, ListView.Beginning);
    }

    property Item hotCell: null
    property var peek: null
    property var sub: []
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

    component Cell: Column {
        id: cell
        required property var modelData
        readonly property bool on: root.sel === modelData.k
        readonly property string resolvedSrc: modelData.src ?? (modelData.iconName !== undefined ? root.icon(modelData.iconName) : "")
        width: listView.width / 6
        height: 88 + spacing + label.implicitHeight
        spacing: 10
        HoverHandler {
            enabled: root.mode === 2
            onHoveredChanged: if (hovered) root.hover(cell); else if (root.hotCell === cell) root.hotCell = null
        }

        Rectangle {
            id: disc
            anchors.horizontalCenter: parent.horizontalCenter
            width: 88
            height: 88
            radius: 44
            color: cell.modelData.fill ?? (cell.on ? Theme.fg : Theme.tile("panels"))
            border { width: cell.modelData.fill ? 1 : 0; color: Theme.s3 }
            Rectangle { visible: cell.on && !!cell.modelData.fill; anchors.centerIn: parent; width: 104; height: 104; radius: 52; color: "transparent"; border { width: 2; color: Theme.fg } }
            Rectangle { id: inner; visible: !!cell.modelData.dot; anchors.centerIn: parent; width: 40; height: 40; radius: 20; color: cell.modelData.dot ?? "transparent" }
            Rectangle { visible: !!cell.modelData.now; anchors.centerIn: parent; width: 14; height: 14; radius: 7; color: Theme.on(inner.visible ? inner.color : disc.color) }
            Image {
                anchors.centerIn: parent
                visible: status === Image.Ready
                width: 44
                height: 44
                source: root.visible ? cell.resolvedSrc : ""
                sourceSize: Qt.size(44, 44)
                asynchronous: true
                retainWhileLoading: true
                layer.enabled: root.visible && visible
                layer.effect: Dm { step: 2.5 }
            }
            TapHandler { onTapped: { root.sel = cell.modelData.k; root.launch(); } }
            HoverHandler { cursorShape: Qt.PointingHandCursor }
        }
        Text {
            id: label
            width: parent.width - 8
            anchors.horizontalCenter: parent.horizontalCenter
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            readonly property var hl: cell.modelData.hl ?? []
            textFormat: hl.length ? Text.StyledText : Text.PlainText
            text: !hl.length ? (cell.modelData.name ?? "") : [...(cell.modelData.name ?? "")].map((c, i) => {
                const e = c === "<" ? "&lt;" : c === "&" ? "&amp;" : c;
                return hl.includes(i) ? `<font color="${Theme.fg}">${e}</font>` : e;
            }).join("")
            font { family: Theme.ui; pixelSize: 14 }
            color: cell.on ? Theme.fg : Theme.grey
        }
    }
}
