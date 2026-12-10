import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs
import qs.components

// буфер обмена: панель из семьи лаунчера, только шире — слева история cliphist строками, справа выбранная запись целиком.
// Поиск-пилюля с красной кареткой, фильтры чипами (Tab): all / text / links / images. Тип — глиф в круге, картинка —
// миниатюра точками, цвет — сам цвет. Выбранная строка — белая пилюля. ⏎ — в буфер, вставляешь сам Ctrl+V
PanelWindow {
    id: root

    readonly property var types: ({
        code: "\u{F0169}", text: "\u{F09A8}", link: "\u{F0337}", image: "\u{F02E9}", color: "\u{F03D8}", file: "\u{F0214}"
    })
    readonly property var filters: ["all", "text", "links", "images"]
    // ponytail: кэш картинок общий с demonshot — те же файлы в XDG_RUNTIME_DIR, чистится с выходом из сессии
    readonly property string cache: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/demonshot-clip-"

    property var entries: [] // { id, text, lower, preview, type }
    property var held: []
    property int filter: 0
    property int sel: 0
    property var cached: ({}) // id картинок, уже лежащих в кэше
    property var failed: ({})
    property var imgQueue: []
    property var imgQueued: ({})
    property string _lastRaw: ""
    readonly property string query: input.text.toLowerCase()

    readonly property var view: entries.filter(e =>
        (filter === 0 || filter === 2 && e.type === "link" || filter === 3 && e.type === "image"
            || filter === 1 && e.type !== "link" && e.type !== "image")
        && (!query || e.lower.includes(query)))
    readonly property var cur: view[sel] ?? null
    // полное содержимое выбранной записи; пока не пришло — превью из списка
    property string full: ""
    property string fullId: ""
    property string decId: ""
    readonly property string body: cur && fullId === cur.id ? full : cur?.text ?? ""

    function kind(t) {
        if (/^\[\[ binary data .* (png|jpe?g|webp|gif|bmp) \d+x\d+ \]\]$/.test(t)) return "image";
        if (t.startsWith("[[ binary data")) return "file";
        if (/^#([0-9a-f]{3}|[0-9a-f]{6}|[0-9a-f]{8})$/i.test(t)) return "color";
        if (/^https?:\/\/\S+$/.test(t)) return "link";
        if (/^(file:\/\/|~?\/)\S+$/.test(t)) return "file";
        // ponytail: код угадываем по скобкам и знакомым командам; промахнулись — покажется текстом
        if (/[{};]|^(sudo|git|cd|qs|hyprctl|pacman|paru|yay|npm|cargo|systemctl|sh|bash|curl) /.test(t)) return "code";
        return "text";
    }
    // картинка: [размер, формат, ширина, высота] из «[[ binary data 340 KiB png 1920x1080 ]]»
    function img(e) { return e?.text.match(/binary data (.+) (\w+) (\d+)x(\d+) \]\]$/)?.slice(1) ?? ["", "", 0, 0]; }
    // css #RRGGBBAA → qt #AARRGGBB
    function rgb(s) { s = s.trim(); return s.length === 9 ? "#" + s.slice(7) + s.slice(1, 7) : s; }

    property bool shown: false
    property real t: shown ? 1 : 0
    Behavior on t { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }

    function open() {
        list.running = true;
        input.text = "";
        filter = 0;
        sel = 0;
        shown = true;
    }
    function close() { shown = false; }
    function toggle() { shown ? close() : open(); }
    function move(d) { if (view.length) sel = Math.max(0, Math.min(sel + d, view.length - 1)); }

    function fire() {
        if (!cur) return;
        Quickshell.execDetached(["sh", "-c", 'cliphist decode "$1" | wl-copy', "sh", cur.id]);
        close();
    }
    // ponytail: закреп только защищает от удаления; max-items у cliphist всё равно вытеснит старое
    function hold() {
        const id = cur?.id;
        if (!id) return;
        held = held.includes(id) ? held.filter(h => h !== id) : [...held, id];
        heldFile.setText(held.join("\n"));
    }
    function ensureCached(id, urgent) {
        if (!id || cached[id] || failed[id] || imgQueued[id]) return;
        imgQueued[id] = true;
        if (urgent) imgQueue.unshift(id);
        else imgQueue.push(id);
        pumpImgQueue();
    }
    function pumpImgQueue() {
        for (const w of [imgW0, imgW1]) {
            if (!w.running && imgQueue.length) {
                const id = imgQueue.shift();
                w.imgId = id;
                w.exec(["sh", "-c", 'f="$1$2"; [ -s "$f" ] || { cliphist decode "$2" > "$f.$$" && mv "$f.$$" "$f" || { rm -f "$f.$$"; exit 1; }; }', "sh", root.cache, id]);
            }
        }
    }
    function finishImg(id, code) {
        delete imgQueued[id];
        if (code === 0) cached = Object.assign({}, cached, { [id]: true });
        else failed[id] = true;
        pumpImgQueue();
    }
    Process { id: imgW0; property string imgId: ""; onExited: code => root.finishImg(imgId, code) }
    Process { id: imgW1; property string imgId: ""; onExited: code => root.finishImg(imgId, code) }

    function burn() {
        const it = cur;
        if (!it || held.includes(it.id)) return;
        // оптимистично убираем строку и чистим кэш в tmpfs
        entries = entries.filter(e => e.id !== it.id);
        _lastRaw = "";
        Quickshell.execDetached(["sh", "-c", 'printf "%s\\t\\n" "$1" | cliphist delete; rm -f "$2$1" "$2$1".*', "sh", it.id, root.cache]);
    }

    onQueryChanged: sel = 0
    onFilterChanged: sel = 0
    onViewChanged: sel = Math.max(0, Math.min(sel, view.length - 1))
    onSelChanged: rows.positionViewAtIndex(sel, ListView.Contain)
    onCurChanged: {
        if (!cur || !shown) return;
        if (cur.type === "image") ensureCached(cur.id, true);
        else decode.restart();
    }
    onVisibleChanged: if (visible) input.forceActiveFocus()

    Process {
        id: list
        command: ["cliphist", "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (text === root._lastRaw) return;
                root._lastRaw = text;
                const parsed = [];
                const liveImg = [];
                for (const l of text.split("\n")) {
                    const tab = l.indexOf("\t");
                    if (tab < 0) continue;
                    const id = l.slice(0, tab);
                    const t = l.slice(tab + 1);
                    const type = root.kind(t);
                    parsed.push({ id, text: t, lower: t.toLowerCase(), preview: t.replace(/\s+/g, " ").trim(), type });
                    if (type === "image") liveImg.push(id);
                }
                root.entries = parsed;
                // подчищаем осиротевшие картинки в $XDG_RUNTIME_DIR (tmpfs = RAM), которых уже нет в cliphist
                Quickshell.execDetached(["sh", "-c",
                    'pfx=$1; shift; keep=" $* "; for f in "$pfx"*; do [ -e "$f" ] || continue; id=${f#"$pfx"}; case $keep in *" $id "*) ;; *) rm -f "$f" ;; esac; done',
                    "sh", root.cache].concat(liveImg));
            }
        }
    }
    Process {
        id: dec
        stdout: StdioCollector { onStreamFinished: { root.full = text; root.fullId = root.decId; } }
    }
    // стрелку держат — не дёргаем cliphist на каждую строку. Бинарное не раскодируем: картинки кэширует очередь, прочее — мусор
    Timer {
        id: decode
        interval: 80
        onTriggered: {
            if (!root.visible || !root.cur || root.cur.text.startsWith("[[ binary data")) return;
            root.decId = root.cur.id;
            dec.exec(["sh", "-c", 'cliphist decode "$1" | head -c 4000', "sh", root.cur.id]);
        }
    }
    FileView {
        id: heldFile
        path: Quickshell.statePath("clip-held")
        blockLoading: true
        atomicWrites: true
        printErrors: false
        onLoaded: root.held = text().split("\n").filter(l => l)
    }

    visible: t > 0
    anchors { left: true; right: true; top: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "glyph-clip"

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
            width: 1120
            height: Math.min(stage.height - 280, 760)
            opacity: root.t
            radius: Theme.corner(44)
            color: panelGlass.ready ? "transparent" : Theme.surf("panels", false)
            border { width: panelGlass.ready ? 0 : 1; color: Theme.rim("panels") }
            Glass { wall: panelGlass; part: "panels"; rad: panel.radius; rx: panel.x; ry: panel.y; sw: stage.width; sh: stage.height }
            MouseArea { anchors.fill: parent }

            // поиск: пилюля, красная каретка, чипы фильтров — как у лаунчера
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
                    focus: true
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
                        text: "Search clipboard"
                        font: input.font
                        color: Theme.mute
                    }
                    Keys.onPressed: e => {
                        const ctrl = e.modifiers & Qt.ControlModifier;
                        if (e.key === Qt.Key_Escape) root.close();
                        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) root.fire();
                        else if (e.key === Qt.Key_Tab) root.filter = (root.filter + 1) % 4;
                        else if (e.key === Qt.Key_Backtab) root.filter = (root.filter + 3) % 4;
                        else if (e.key === Qt.Key_Down || ctrl && e.key === Qt.Key_J) root.move(1);
                        else if (e.key === Qt.Key_Up || ctrl && e.key === Qt.Key_K) root.move(-1);
                        else if (ctrl && e.key === Qt.Key_P) root.hold();
                        else if (e.key === Qt.Key_Delete) root.burn();
                        else return;
                        e.accepted = true;
                    }
                }
                Row {
                    id: chips
                    anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    spacing: 6
                    Repeater {
                        model: root.filters
                        Rectangle {
                            required property string modelData
                            required property int index
                            width: chip.width + 32
                            height: chip.height + 20
                            radius: height / 2
                            color: root.filter === index ? Theme.fg : "transparent"
                            Lb { id: chip; anchors.centerIn: parent; text: parent.modelData; px: 11; color: root.filter === parent.index ? Theme.ink : Theme.grey }
                            TapHandler { onTapped: { root.filter = parent.index; input.forceActiveFocus(); } }
                        }
                    }
                }
            }

            Row {
                id: head
                x: 42
                y: search.y + search.height + 30
                spacing: 14
                Num { anchors.baseline: hlab.baseline; text: root.view.length; font.pixelSize: 34 }
                Lb { id: hlab; text: root.view.length === 1 ? "entry" : "entries" }
            }

            ListView {
                id: rows
                anchors { left: parent.left; leftMargin: 34; top: head.bottom; topMargin: 18; bottom: parent.bottom; bottomMargin: 34 }
                width: 500
                clip: true
                spacing: 4
                model: root.view
                boundsBehavior: Flickable.StopAtBounds
                delegate: Entry {}
            }

            // выбранная запись целиком
            Rectangle {
                id: card
                anchors { left: rows.right; leftMargin: 24; right: parent.right; rightMargin: 34; top: head.top; bottom: parent.bottom; bottomMargin: 34 }
                radius: Theme.corner(40)
                color: Theme.tile("panels")

                Lb { id: kindLb; x: 30; y: 30; text: root.cur ? `${root.cur.type} · ${root.sel + 1} of ${root.view.length}` : "" }
                Row {
                    anchors { right: parent.right; rightMargin: 30; verticalCenter: kindLb.verticalCenter }
                    visible: !!root.cur && root.held.includes(root.cur.id)
                    spacing: 8
                    Icon { anchors.verticalCenter: parent.verticalCenter; text: "\u{F0403}"; font.pixelSize: 15 }
                    Lb { text: "pinned"; color: Theme.fg }
                }
                Loader {
                    anchors { left: parent.left; right: parent.right; top: kindLb.bottom; bottom: parent.bottom; margins: 30; topMargin: 26 }
                    clip: true
                    active: root.visible
                    sourceComponent: root.cur ? ({ text: textPv, code: codePv, link: linkPv, color: colorPv, image: imagePv, file: filePv })[root.cur.type] : emptyPv
                }
            }

            Row {
                anchors { horizontalCenter: parent.horizontalCenter; top: parent.bottom; topMargin: 28 }
                spacing: 34
                Repeater {
                    model: ["↑↓ select", "↵ copy", "tab filter", "^p pin", "del delete", "esc close"]
                    Lb { required property string modelData; text: modelData }
                }
            }
        }
    }

    // строка истории: круг 48 (глиф / миниатюра точками / сам цвет), текст в одну строку, справа номер Doto.
    // Выбранная — белая пилюля, текст чёрный
    component Entry: Rectangle {
        id: row
        required property var modelData
        required property int index
        readonly property string type: modelData.type
        readonly property var m: type === "image" ? root.img(modelData) : null
        readonly property bool on: root.sel === index
        width: rows.width
        height: 64
        radius: Theme.corner(32)
        color: on ? Theme.fg : "transparent"

        Rectangle {
            id: dot
            x: 8
            anchors.verticalCenter: parent.verticalCenter
            width: 48
            height: 48
            radius: 24
            color: row.type === "color" ? root.rgb(row.modelData.text) : row.on ? Theme.ink : Theme.tile("panels")
            border { width: row.type === "color" ? 1 : 0; color: Theme.s3 }
            Icon {
                anchors.centerIn: parent
                visible: row.type !== "image" && row.type !== "color"
                text: root.types[row.type]
                font.pixelSize: 22
            }
            Loader {
                anchors.fill: parent
                active: root.visible && row.type === "image"
                sourceComponent: Art {
                    step: 3
                    cache: false
                    thumbSize: Qt.size(48, 48)
                    url: root.cached[row.modelData.id] ? "file://" + root.cache + row.modelData.id : ""
                }
            }
        }
        Component.onCompleted: if (row.type === "image") root.ensureCached(row.modelData.id, false)
        onModelDataChanged: if (row.type === "image") root.ensureCached(row.modelData.id, false)
        Column {
            anchors { left: dot.right; leftMargin: 14; right: tail.left; rightMargin: 14; verticalCenter: parent.verticalCenter }
            spacing: 3
            Text {
                width: parent.width
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: row.m ? `${row.m[2]}×${row.m[3]}` : row.modelData.preview
                font { family: Theme.ui; pixelSize: 15; weight: Font.Medium }
                color: row.on ? Theme.ink : Theme.fg
            }
            Lb {
                text: row.m ? `image · ${row.m[1]} · ${row.m[0]}` : row.type
                px: 10
                color: row.on ? Theme.ink : Theme.grey
                opacity: row.on ? 0.6 : 1
            }
        }
        Row {
            id: tail
            anchors { right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter }
            spacing: 12
            Icon { anchors.verticalCenter: parent.verticalCenter; visible: root.held.includes(row.modelData.id); text: "\u{F0403}"; font.pixelSize: 16; color: row.on ? Theme.ink : Theme.fg }
            Num { anchors.verticalCenter: parent.verticalCenter; text: String(row.index + 1).padStart(2, "0"); font.pixelSize: 26; color: row.on ? Theme.ink : Theme.mute }
        }
        // клик — выбрать, по выбранной — скопировать
        TapHandler {
            onTapped: {
                if (row.on) root.fire();
                else root.sel = row.index;
            }
        }
        HoverHandler { cursorShape: Qt.PointingHandCursor }
    }

    // ---- превью по типам: Loader растягивает их на карточку. Содержимое буфера — только PlainText: там бывает html ----
    Component {
        id: textPv
        Text {
            text: root.body.trim()
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            elide: Text.ElideRight
            font { family: Theme.ui; pixelSize: 26; weight: Font.Light }
            lineHeight: 1.2
            color: Theme.fg
        }
    }
    Component {
        id: codePv
        // ponytail: длинные строки просто обрезаются краем карточки
        Text {
            text: root.body.replace(/\s+$/, "")
            textFormat: Text.PlainText
            font { family: Theme.mono; pixelSize: 14 }
            lineHeight: 1.6
            color: Theme.fg
        }
    }
    Component {
        id: linkPv
        Column {
            spacing: 14
            Text {
                width: parent.width
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: root.body.match(/^\w+:\/\/([^\/?#]+)/)?.[1] ?? root.body
                font { family: Theme.ui; pixelSize: 44; weight: Font.Medium; letterSpacing: -0.88 }
                color: Theme.fg
            }
            Mono { text: root.body.trim() }
        }
    }
    Component {
        id: colorPv
        Column {
            readonly property color c: root.rgb(root.body)
            spacing: 28
            Rectangle { width: 200; height: 200; radius: 100; color: parent.c; border { width: 1; color: Theme.s3 } }
            Num { textFormat: Text.PlainText; text: root.body.trim().toUpperCase(); font.pixelSize: 64 }
            Lb { text: `rgb ${[parent.c.r, parent.c.g, parent.c.b].map(v => Math.round(v * 255)).join(" ")}` }
        }
    }
    Component {
        id: imagePv
        // картинка точками, как обложки: монохром, шаг 3
        Column {
            id: ipv
            readonly property var m: root.img(root.cur)
            spacing: 22
            Image {
                width: parent.width
                height: parent.height - dims.height - parent.spacing
                source: width > 0 && height > 0 && root.cached[root.cur?.id] ? "file://" + root.cache + root.cur.id : ""
                sourceSize: Qt.size(Math.max(1, width), Math.max(1, height))
                cache: false
                fillMode: Image.PreserveAspectFit
                horizontalAlignment: Image.AlignLeft
                asynchronous: true
                layer.enabled: visible && status === Image.Ready
                layer.effect: Dm { step: 3 }
            }
            Row {
                id: dims
                spacing: 14
                Num { anchors.baseline: dlab.baseline; text: `${ipv.m[2]}×${ipv.m[3]}`; font.pixelSize: 34 }
                Lb { id: dlab; text: `${ipv.m[1]} · ${ipv.m[0]}` }
            }
        }
    }
    Component {
        id: filePv
        Column {
            spacing: 20
            Rectangle {
                width: 96
                height: 96
                radius: 48
                color: Theme.s3
                Icon { anchors.centerIn: parent; text: root.types.file; font.pixelSize: 40 }
            }
            Text {
                width: parent.width
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: root.body.trim().replace(/\/$/, "").split("/").pop()
                font { family: Theme.ui; pixelSize: 34; weight: Font.Medium; letterSpacing: -0.68 }
                color: Theme.fg
            }
            Mono { text: root.body.trim() }
        }
    }
    Component {
        id: emptyPv
        Item {
            Column {
                anchors.centerIn: parent
                spacing: 18
                Icon { anchors.horizontalCenter: parent.horizontalCenter; text: "\u{F014C}"; font.pixelSize: 48; color: Theme.mute }
                Lb { anchors.horizontalCenter: parent.horizontalCenter; text: root.entries.length ? "no matches" : "clipboard is empty" }
            }
        }
    }

    // полный путь / адрес мелко под крупным именем
    component Mono: Text {
        width: parent?.width ?? 0
        textFormat: Text.PlainText
        wrapMode: Text.WrapAnywhere
        maximumLineCount: 8
        elide: Text.ElideRight
        font { family: Theme.mono; pixelSize: 14 }
        lineHeight: 1.5
        color: Theme.grey
    }
}
