import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import qs
import qs.components

// правка снимка: экран почти чёрный, снимок в рамке с точками по углам, как у прицела; инструменты — чипы в пилюле,
// чернила — круги, толщина — точки. Метки живут в пикселях снимка; ⏎ запекает их поверх файла (grabToImage в родном размере) и кладёт в буфер
Scope {
    id: root

    readonly property var tools: ["pen", "arrow", "rect", "blur", "text"]
    readonly property var hotkeys: [Qt.Key_P, Qt.Key_A, Qt.Key_R, Qt.Key_B, Qt.Key_T]
    // чернила запекаются в файл — от темы не зависят. Красный здесь — содержимое снимка, не интерфейс
    readonly property var inks: [Theme.nothingRed, "#FFFFFF", "#000000", "#8C8C8C"]
    readonly property var sizes: [3, 6, 12] // толщина в логических пикселях; в снимке — × dpr

    property string shot: ""
    property var scr: null
    property int tool: 0
    property int ink: 0
    property int size: 1
    property var marks: []  // { k: "pen", c, w, pts } · { k: "arrow" | "rect" | "blur", c, w, x1, y1, x2, y2 } · { k: "text", c, s, x, y, t }
    property var live: null // метка, которую тянут прямо сейчас
    readonly property real dpr: scr?.devicePixelRatio ?? 1
    readonly property real w: sizes[size] * dpr

    readonly property bool visible: win.visible

    function open(path, screen) {
        shot = path;
        scr = screen;
        marks = [];
        live = null;
        typing.visible = false;
        win.shown = true;
        st.forceActiveFocus();
    }
    function close() { win.shown = false; }

    function commitWord() {
        if (!typing.visible) return;
        if (typing.text.trim())
            marks = marks.concat([{ k: "text", c: inks[ink], s: typing.font.pixelSize, x: typing.x, y: typing.y, t: typing.text }]);
        typing.visible = false;
        st.forceActiveFocus();
    }

    function save() {
        commitWord();
        // ponytail: снимок перезаписывается; оригинал рядом — если захочется откатывать правки
        canvas.grabToImage(r => {
            if (!r.saveToFile(root.shot)) return;
            Quickshell.execDetached(["sh", "-c", 'wl-copy -t image/png < "$1"', "sh", root.shot]);
            root.close();
        }, Qt.size(img.implicitWidth, img.implicitHeight));
    }

    PanelWindow {
        id: win

        property bool shown: false
        property real t: shown ? 1 : 0
        Behavior on t { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }

        screen: root.scr
        visible: t > 0
        onVisibleChanged: {
            if (!visible) {
                root.shot = "";
                root.marks = [];
                root.live = null;
            }
        }
        anchors { left: true; right: true; top: true; bottom: true }
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        WlrLayershell.namespace: "glyph-shot"

        Rectangle { anchors.fill: parent; color: Theme.fade(Theme.bg, 0.96); opacity: win.t }

        Stage {
            id: st
            focus: true
            Keys.onPressed: e => {
                const t = root.hotkeys.indexOf(e.key);
                if (e.key === Qt.Key_Escape) root.close();
                else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || (e.key === Qt.Key_S && e.modifiers & Qt.ControlModifier)) root.save();
                else if (e.key === Qt.Key_Z && e.modifiers & Qt.ControlModifier) root.marks = root.marks.slice(0, -1);
                else if (t >= 0) root.tool = t;
                else if (e.key >= Qt.Key_1 && e.key <= Qt.Key_4) root.ink = e.key - Qt.Key_1;
                else if (e.key === Qt.Key_BracketLeft) root.size = Math.max(0, root.size - 1);
                else if (e.key === Qt.Key_BracketRight) root.size = Math.min(2, root.size + 1);
                else return;
                e.accepted = true;
            }

            // снимок вписан между подписями и пилюлей, крупнее 1:1 не растёт; доезжает из 96%
            Item {
                id: frame
                readonly property real fit: Math.min(1 / (root.dpr * Theme.s), (st.width - 240) / Math.max(1, img.implicitWidth),
                                                     (st.height - 140 - 220) / Math.max(1, img.implicitHeight))
                width: img.implicitWidth * fit
                height: img.implicitHeight * fit
                x: (st.width - width) / 2
                y: 140 + (st.height - 140 - 220 - height) / 2
                opacity: win.t
                scale: 0.96 + 0.04 * win.t

                Item {
                    id: canvas
                    width: img.implicitWidth
                    height: img.implicitHeight
                    scale: frame.fit
                    transformOrigin: Item.TopLeft

                    Image {
                        id: img
                        source: win.visible && root.shot ? "file://" + root.shot : ""
                        cache: false // после сохранения тот же путь — перечитать
                        smooth: true
                        mipmap: true
                    }
                    Repeater {
                        // по числу: при добавлении новой метки существующие делегаты/FBO не пересоздаются
                        model: root.marks.length
                        Mark { required property int index; m: root.marks[index]; src: img }
                    }
                    // постоянная живая метка вместо Repeater([live]): не уничтожает Shape/FBO на каждый шаг мыши
                    Mark {
                        visible: !!root.live
                        m: root.live
                        src: img
                        liveDrag: true
                    }

                    TextInput {
                        id: typing
                        visible: false
                        font { family: Theme.ui; pixelSize: root.w * 6; weight: Font.DemiBold }
                        color: root.inks[root.ink]
                        selectionColor: Theme.s3
                        cursorDelegate: Rectangle { width: 2 * root.dpr; color: Theme.accent } // каретка — «живое»
                        onAccepted: root.commitWord()
                        Keys.onEscapePressed: { visible = false; st.forceActiveFocus(); }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: root.tool === 4 ? Qt.IBeamCursor : Qt.CrossCursor
                        onPressed: e => {
                            root.commitWord();
                            const c = root.inks[root.ink];
                            if (root.tool === 0) root.live = { k: "pen", c, w: root.w, pts: [Qt.point(e.x, e.y)] };
                            else if (root.tool === 4) {
                                typing.text = "";
                                typing.x = e.x;
                                typing.y = e.y - typing.height / 2;
                                typing.visible = true;
                                typing.forceActiveFocus();
                            } else root.live = { k: root.tools[root.tool], c, w: root.w, x1: e.x, y1: e.y, x2: e.x, y2: e.y };
                        }
                        onPositionChanged: e => {
                            const l = root.live;
                            if (!l) return;
                            if (l.k === "pen") {
                                // децимация по дистанции ≥ 2*dpr: плавный штрих без сотен лишних вершин
                                const last = l.pts[l.pts.length - 1];
                                const minStep = 2 * root.dpr;
                                if ((e.x - last.x) * (e.x - last.x) + (e.y - last.y) * (e.y - last.y) < minStep * minStep) return;
                                root.live = Object.assign({}, l, { pts: l.pts.concat([Qt.point(e.x, e.y)]) });
                            } else {
                                root.live = Object.assign({}, l, { x2: e.x, y2: e.y });
                            }
                        }
                        onReleased: {
                            const l = root.live;
                            root.live = null;
                            if (l && (l.k === "pen" ? l.pts.length > 1 : Math.hypot(l.x2 - l.x1, l.y2 - l.y1) > 4 * root.dpr))
                                root.marks = root.marks.concat([l]);
                        }
                    }
                }

                // рамка и точки по углам — как у прицела
                Rectangle { anchors.fill: parent; anchors.margins: -1; color: "transparent"; border { width: 1; color: Theme.s3 } }
                Repeater {
                    model: 4
                    Rectangle {
                        required property int index
                        x: (index % 2 ? frame.width : 0) - 6
                        y: (index > 1 ? frame.height : 0) - 6
                        width: 12
                        height: 12
                        radius: 6
                        color: Theme.fg
                    }
                }
                Item {
                    y: -height - 18
                    width: parent.width
                    height: dims.height
                    Lb { x: 2; anchors.bottom: parent.bottom; text: `edit · ${root.tools[root.tool]}`; color: Theme.fg }
                    Row {
                        anchors.right: parent.right
                        anchors.rightMargin: 2
                        spacing: 14
                        Lb { anchors.bottom: parent.bottom; text: `${root.marks.length} ${root.marks.length === 1 ? "mark" : "marks"}` }
                        Num { id: dims; text: `${img.implicitWidth}×${img.implicitHeight}` }
                    }
                }
            }

            // инструменты — чипы; дальше чернила кругами и толщина точками. Доезжают снизу
            Column {
                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 44 - 24 * (1 - win.t) }
                opacity: win.t
                spacing: 12
                Pill {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 6
                    Repeater {
                        model: root.tools
                        Chip {
                            required property string modelData
                            required property int index
                            text: modelData
                            on: index === root.tool
                            onClicked: { root.commitWord(); root.tool = index; }
                        }
                    }
                    Sep {}
                    Repeater {
                        model: root.inks
                        // выбранные чернила — в кольце White
                        Item {
                            required property color modelData
                            required property int index
                            width: 30
                            height: 36
                            Rectangle {
                                anchors.centerIn: parent
                                width: 26
                                height: 26
                                radius: 13
                                color: "transparent"
                                border { width: 1.5; color: index === root.ink ? Theme.fg : "transparent" }
                            }
                            Rectangle {
                                anchors.centerIn: parent
                                width: 16
                                height: 16
                                radius: 8
                                color: modelData
                                border { width: 1; color: Theme.s3 }
                            }
                            TapHandler { onTapped: root.ink = index }
                        }
                    }
                    Sep {}
                    Repeater {
                        model: root.sizes
                        Item {
                            required property int modelData
                            required property int index
                            width: 26
                            height: 36
                            Rectangle {
                                anchors.centerIn: parent
                                width: modelData + 4
                                height: width
                                radius: width / 2
                                color: index === root.size ? Theme.fg : Theme.mute
                                Behavior on color { ColorAnimation { duration: Theme.t } }
                            }
                            TapHandler { onTapped: root.size = index }
                        }
                    }
                    Item { width: 8; height: 36 }
                }
                Pill {
                    anchors.horizontalCenter: parent.horizontalCenter
                    height: 36
                    pad: 22
                    spacing: 28
                    Repeater {
                        model: ["p a r b t tool", "1–4 ink", "[ ] size", "ctrl+z undo", "↵ save · copy", "esc discard"]
                        Lb { required property string modelData; text: modelData; px: 10 }
                    }
                }
            }
        }
    }

    // разделитель в пилюле — точка Mute
    component Sep: Item {
        width: 18
        height: 36
        Rectangle { anchors.centerIn: parent; width: 4; height: 4; radius: 2; color: Theme.mute }
    }

    // одна метка в пикселях снимка
    component Mark: Item {
        id: mk
        property var m
        property Item src // снимок для blur: id файла внутрь inline-компонента не видны
        property bool liveDrag: false
        readonly property string kind: m?.k ?? ""
        readonly property real x0: m ? Math.min(m.x1 ?? 0, m.x2 ?? 0) : 0
        readonly property real y0: m ? Math.min(m.y1 ?? 0, m.y2 ?? 0) : 0
        readonly property real w0: m ? Math.abs((m.x2 ?? 0) - (m.x1 ?? 0)) : 0
        readonly property real h0: m ? Math.abs((m.y2 ?? 0) - (m.y1 ?? 0)) : 0

        // привязка к kind (строке), а не к m: обновление координат при движении мыши не пересоздаёт Loader/Shape/FBO
        Loader {
            active: mk.kind !== ""
            sourceComponent: ({ pen: pen, arrow: arrow, rect: rectC, blur: blur, text: word })[mk.kind] ?? null
        }

        Component {
            id: pen
            Shape {
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeColor: mk.m?.c ?? "transparent"
                    strokeWidth: mk.m?.w ?? 1
                    fillColor: "transparent"
                    capStyle: ShapePath.RoundCap
                    joinStyle: ShapePath.RoundJoin
                    PathPolyline { path: mk.m?.pts ?? [] }
                }
            }
        }
        Component {
            id: arrow
            Shape {
                id: ar
                readonly property real x1: mk.m?.x1 ?? 0
                readonly property real y1: mk.m?.y1 ?? 0
                readonly property real x2: mk.m?.x2 ?? 0
                readonly property real y2: mk.m?.y2 ?? 0
                readonly property real a: Math.atan2(y2 - y1, x2 - x1)
                readonly property real hl: (mk.m?.w ?? 1) * 4
                readonly property point base: Qt.point(x2 - Math.cos(a) * hl * 0.8, y2 - Math.sin(a) * hl * 0.8)
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeColor: mk.m?.c ?? "transparent"
                    strokeWidth: mk.m?.w ?? 1
                    fillColor: "transparent"
                    capStyle: ShapePath.RoundCap
                    PathPolyline { path: [Qt.point(ar.x1, ar.y1), ar.base] }
                }
                ShapePath {
                    strokeColor: "transparent"
                    fillColor: mk.m?.c ?? "transparent"
                    PathPolyline {
                        path: [Qt.point(ar.x2, ar.y2),
                               Qt.point(ar.x2 - Math.cos(ar.a - 0.45) * ar.hl, ar.y2 - Math.sin(ar.a - 0.45) * ar.hl),
                               Qt.point(ar.x2 - Math.cos(ar.a + 0.45) * ar.hl, ar.y2 - Math.sin(ar.a + 0.45) * ar.hl),
                               Qt.point(ar.x2, ar.y2)]
                    }
                }
            }
        }
        Component {
            id: rectC
            Rectangle {
                readonly property real sw: mk.m?.w ?? 1
                x: mk.x0 - sw / 2
                y: mk.y0 - sw / 2
                width: mk.w0 + sw
                height: mk.h0 + sw
                color: "transparent"
                border { width: sw; color: mk.m?.c ?? "transparent" }
            }
        }
        // blur: кусок статичного снимка крупными пикселями — live: false + scheduleUpdate при изменении рамки
        Component {
            id: blur
            ShaderEffectSource {
                id: blurSrc
                readonly property real px: (mk.m?.w ?? 3) * 3
                visible: mk.w0 >= 1 && mk.h0 >= 1
                x: mk.x0
                y: mk.y0
                width: mk.w0
                height: mk.h0
                live: false
                sourceItem: visible ? mk.src : null
                sourceRect: Qt.rect(mk.x0, mk.y0, Math.max(1, mk.w0), Math.max(1, mk.h0))
                textureSize: Qt.size(Math.max(1, Math.ceil(mk.w0 / px)), Math.max(1, Math.ceil(mk.h0 / px)))
                smooth: false
                Component.onCompleted: if (visible) scheduleUpdate()
                onSourceRectChanged: if (visible) scheduleUpdate()
                onTextureSizeChanged: if (visible) scheduleUpdate()
            }
        }
        Component {
            id: word
            Text {
                x: mk.m?.x ?? 0
                y: mk.m?.y ?? 0
                text: mk.m?.t ?? ""
                font { family: Theme.ui; pixelSize: mk.m?.s ?? 24; weight: Font.DemiBold }
                color: mk.m?.c ?? "#FFFFFF"
                style: Text.Outline
                styleColor: mk.m && Qt.colorEqual(mk.m.c, "#000000") ? "#FFFFFF" : "#000000"
            }
        }
    }
}
