import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Wayland
import qs
import qs.components

// vpn: Super+P. Фоновый контроллер (портал, kill switch, состояние System/TUN) живёт в лёгком Scope без окон и curl;
// тяжёлая панель (500 точек трафика, кольцо, DBusMenu узлов и стрим curl /traffic) грузится через LazyLoader только при открытии
Scope {
    id: root

    // ---- verge: минимальный трей для портала и статуса туннеля ----
    readonly property var verge: Sys.verge
    function child(op, pre) { return op.children.values.find(e => e.text.startsWith(pre)) ?? null; }
    function checked(op, pre) { return child(op, pre)?.checkState === Qt.Checked; }
    QsMenuOpener { id: tray; menu: root.verge?.menu ?? null }

    readonly property bool sys: checked(tray, "System Proxy")
    readonly property bool tun: checked(tray, "TUN Mode")

    // нажать пункт трея; несколько — по очереди: verge после каждого пересобирает меню
    property var queue: []
    function press(label) {
        queue = queue.concat([label]);
        if (!presser.running) presser.start();
    }
    Timer {
        id: presser
        interval: 350
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            const [l, ...rest] = root.queue;
            root.queue = rest;
            root.child(tray, l)?.triggered();
            if (!rest.length) stop();
        }
    }

    // ---- туннель: System proxy или TUN ----
    readonly property bool live: sys || tun
    property var kept: ["System Proxy", "TUN Mode"]
    property int want: -1
    readonly property bool connected: want >= 0 ? want === 1 : live
    onLiveChanged: { want = -1; wall(); }
    Timer { id: wantT; interval: 5000; onTriggered: root.want = -1 }
    function flip() {
        if (!verge) return Quickshell.execDetached(["clash-verge"]);
        if (connected) {
            kept = [sys && "System Proxy", tun && "TUN Mode"].filter(Boolean);
            kept.forEach(l => press(l));
            want = 0;
        } else {
            (kept.length ? kept : ["System Proxy", "TUN Mode"]).forEach(l => press(l));
            want = 1;
        }
        wantT.restart();
    }
    property date since: new Date()
    onConnectedChanged: if (connected) since = new Date()

    // ---- captive portal ----
    readonly property bool portal: Theme.state.vpnPortal
    readonly property bool ready: child(tray, "System Proxy") !== null
    onReadyChanged: wall()
    property bool seen: false
    property bool opened: false
    property bool killPortal: false
    property bool promptValid: false
    property var wifiNetwork: null
    onWifiNetworkChanged: {
        resetPortalPrompt();
        Qt.callLater(wall);
    }
    function resetPortalPrompt() {
        seen = opened = promptValid = killPortal = false;
        ask.running = false;
        gate.stop();
    }
    function wall() {
        const c = Networking.connectivity;
        if (c === NetworkConnectivity.None || c === NetworkConnectivity.Full) resetPortalPrompt();
        if (c === NetworkConnectivity.Portal && !portal && !killPortal
                && ((connected || kill || killApplied) ? !seen : !opened)) {
            requestSignIn();
        } else if (c === NetworkConnectivity.Full && portal) {
            if (!ready) return verge || Quickshell.execDetached(["clash-verge"]);
            Theme.state.vpnPortal = false;
            if (!connected) flip();
        }
    }
    Connections {
        target: Networking
        function onConnectivityChanged() { root.wall(); }
    }
    function requestSignIn() {
        if (Networking.connectivity !== NetworkConnectivity.Portal) return;
        if (!portal && !killPortal && (connected || kill || killApplied)) {
            if (ask.running) return;
            seen = promptValid = true;
            ask.running = true;
        } else {
            opened = true;
            gate.restart();
        }
    }
    Process {
        id: ask
        command: ["notify-send", "-a", "vpn", "-A", "default=sign in", "Portal", "click to pause VPN protection and open the network sign-in page"]
        stdout: StdioCollector { onStreamFinished: if (root.promptValid && text.trim() === "default") root.signIn() }
        onExited: {
            root.promptValid = false;
            if (!root.seen) Qt.callLater(root.wall);
        }
    }
    function signIn() {
        if (Networking.connectivity !== NetworkConnectivity.Portal) return;
        if (live && connected && !portal) {
            Theme.state.vpnPortal = true;
            flip();
        }
        if (kill || killApplied) killPortal = true;
        gate.restart();
    }
    Timer { id: gate; interval: 1500; onTriggered: if (Networking.connectivity === NetworkConnectivity.Portal) Qt.openUrlExternally("http://neverssl.com") }
    Timer { running: root.portal && !root.connected; interval: 5000; repeat: true; onTriggered: Networking.checkConnectivity() }

    // ---- kill switch: проверяем хелпер на старте только если vpnKill включён, иначе при открытии панели ----
    readonly property string killer: "/usr/local/bin/glyph-kill"
    property bool killable: false
    property bool killChecked: false
    readonly property bool kill: Theme.state.vpnKill && !portal && !killPortal
    property bool killApplied: false
    Process {
        id: killP
        onExited: code => {
            const applied = command[2] === "on";
            if (code === 0) root.killApplied = applied;
            else Quickshell.execDetached(["notify-send", "-a", "vpn", "Kill switch", "Could not change the firewall"]);
            if (applied !== root.kill) root.killApply();
        }
    }
    function killApply() {
        if (!killable || killP.running) return;
        killP.exec(["pkexec", killer, kill ? "on" : "off"]);
    }
    function ensureKillCheck() {
        if (!killChecked && !killCheckP.running) killCheckP.running = true;
    }
    onKillChanged: killApply()
    onKillableChanged: killApply()
    Process {
        id: killCheckP
        running: Theme.state.vpnKill
        command: ["test", "-x", root.killer]
        onExited: code => { root.killChecked = true; root.killable = code === 0; }
    }

    // ---- ленивый UI + curl /traffic (работает только пока панель открыта) ----
    property bool shown: false
    property bool panelAlive: false
    readonly property bool visible: !!winLoader.item?.visible

    function open() {
        ensureKillCheck();
        panelAlive = true;
        shown = true;
        if (winLoader.item) winLoader.item.onOpen();
    }
    function close() { shown = false; }
    function toggle() { shown ? close() : open(); }

    LazyLoader {
        id: winLoader
        active: root.shown || root.panelAlive
        component: PanelWindow {
            id: win

            QsMenuOpener { id: modes; menu: root.child(tray, "Outbound Modes") }
            QsMenuOpener { id: proxies; menu: root.child(tray, "Proxies") }
            QsMenuOpener { id: grp; menu: proxies.children.values.find(e => e.hasChildren) ?? null }

            readonly property var modeNames: ["Rule", "Global", "Direct"]
            readonly property int mode: modeNames.findIndex(m => root.checked(modes, m))
            readonly property string group: (proxies.children.values.find(e => e.hasChildren)?.text ?? "proxy").toLowerCase()

            readonly property var transports: ["tcp", "xhttp", "ws", "grpc", "h2", "http", "httpupgrade", "splithttp", "quic", "kcp", "reality", "hy2", "tuic"]
            readonly property var builtin: ({ DIRECT: ["Direct", "no proxy"], REJECT: ["Reject", "blocked"] })
            function way(e) {
                const m = /^(.*?)\s*\|\s*(\S*?)\s*ms$/.exec(e.text), label = (m?.[1] ?? e.text).trim(), b = builtin[label];
                const flag = [...label].map(c => c.codePointAt(0)).filter(c => c >= 0x1F1E6 && c <= 0x1F1FF).map(c => String.fromCharCode(c - 0x1F1E6 + 65)).join("");
                const words = label.replace(/[^\x20-\x7E]/g, " ").split(/[\s\-_|·]+/).filter(Boolean);
                const cc = b ? "—" : flag || words.find(w => /^[A-Z]{2}$/.test(w)) || "··";
                const via = words.find(w => transports.includes(w.toLowerCase()))?.toLowerCase();
                const name = words.filter(w => w !== cc && !transports.includes(w.toLowerCase())).map(w => w[0] + w.slice(1).toLowerCase()).join(" ");
                return {
                    entry: e, cc, on: e.checkState === Qt.Checked,
                    name: b ? b[0] : name || label,
                    sub: b ? b[1] : [via, ...(kinds[label] ?? [])].filter(Boolean).join(" · "),
                    ms: b ? 0 : parseInt(m?.[2])
                };
            }
            readonly property var ways: grp.children.values.filter(e => !e.isSeparator && e.buttonType !== QsMenuButtonType.None).map(e => way(e))

            function go(i) { const w = ways[i]; if (w && !w.on) w.entry.triggered(); }
            function route(i) { root.child(modes, modeNames[i])?.triggered(); }
            property bool pinging: false
            function ping() { root.child(grp, "Test Latency")?.triggered(); pinging = true; pingT.restart(); }
            Timer { id: pingT; interval: 2500; onTriggered: win.pinging = false }

            // профиль clash-verge
            readonly property string home: (Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share") + "/io.github.clash-verge-rev.clash-verge-rev"
            property var prof: ({})
            FileView {
                path: win.home + "/profiles.yaml"
                printErrors: false
                onLoaded: win.prof = win.parseProf(text())
            }
            function parseProf(t) {
                const cur = /^current: *(\S+)/m.exec(t)?.[1], b = t.split(/\n- /).find(s => s.startsWith(`uid: ${cur}`)) ?? "";
                const f = k => new RegExp(`^ +${k}: *(.*)$`, "m").exec(b)?.[1]?.trim() ?? "";
                return { name: f("name"), host: /\/\/([^/:]+)/.exec(f("url"))?.[1] ?? "local", updated: +f("updated"), spent: (Number(f("upload")) || 0) + (Number(f("download")) || 0), total: +f("total") };
            }
            function bytes(n) {
                const u = ["b", "kb", "mb", "gb", "tb", "pb"];
                let i = 0;
                while (n >= 1024 && i < 5) { n /= 1024; i++; }
                return `${n.toFixed(i > 2 ? 2 : 0)} ${u[i]}`;
            }

            // ядро clash-verge (поддерживает и секрет в кавычках в config.yaml)
            readonly property string core: `d=$1; s=/run/clash-verge-service/users/$(id -u)/verge-mihomo.sock; [ -S "$s" ] || s="$d/verge-mihomo.sock"; `
                + `[ -S "$s" ] || exit 1; sec=$(sed -n "s/^secret:[[:space:]]*['\\"]\\{0,1\\}\\([^'\\"]*\\)['\\"]\\{0,1\\}[[:space:]]*$/\\1/p" "$d/config.yaml" 2>/dev/null | head -1); `
                + `exec curl -sfN -H @- --unix-socket "$s" "http://core$0" <<EOF\nAuthorization: Bearer $sec\nEOF\n`

            property var toll: []
            property real up: 0
            property real down: 0
            property int retryCount: 0
            readonly property var downSpd: speed(down)
            readonly property var upSpd: speed(up)

            Process {
                id: traffic
                running: !!root.verge && root.shown && !retry.running && win.retryCount <= 5
                command: ["sh", "-c", win.core, "/traffic", win.home]
                stdout: SplitParser {
                    onRead: l => {
                        try {
                            const j = JSON.parse(l);
                            win.retryCount = 0;
                            win.up = j.up;
                            win.down = j.down;
                            win.toll = win.toll.slice(-49).concat([[j.up, j.down]]);
                        } catch (e) {}
                    }
                }
                onExited: {
                    if (root.shown && root.verge && win.retryCount < 5) {
                        win.retryCount++;
                        retry.interval = Math.min(45000, 5000 * win.retryCount);
                        retry.restart();
                    } else if (root.shown && root.verge) {
                        win.retryCount = 6;
                    }
                }
            }
            Timer { id: retry; interval: 5000 }

            property int links: 0
            Process {
                id: conns
                command: ["sh", "-c", win.core, "/connections", win.home]
                stdout: StdioCollector { onStreamFinished: { try { win.links = JSON.parse(text).connections?.length ?? 0; } catch (e) {} } }
            }
            Timer { running: win.visible && !!root.verge; interval: 2000; repeat: true; triggeredOnStart: true; onTriggered: conns.running = true }

            property var kinds: ({})
            Process {
                id: kindsP
                command: ["sh", "-c", win.core, "/proxies", win.home]
                stdout: StdioCollector {
                    onStreamFinished: {
                        try {
                            const p = JSON.parse(text).proxies, k = {};
                            for (const n in p) k[n] = [p[n].type.toLowerCase(), p[n].xudp && "xudp"].filter(Boolean);
                            win.kinds = k;
                        } catch (e) {}
                    }
                }
            }

            readonly property var cols: {
                if (!win.visible) return [];
                const pad = Math.max(0, 50 - toll.length);
                let max = 1;
                const raw = [];
                for (let i = 0; i < 50; i++) {
                    const p = i < pad ? [0, 0] : toll[i - pad];
                    raw.push([p[1], p[0]]); // [down, up]
                    if (p[0] > max) max = p[0];
                    if (p[1] > max) max = p[1];
                }
                const lv = v => v > 0 ? Math.max(1, Math.round(5 * v / max)) : 0;
                return raw.map(([i, o]) => [lv(i), lv(o)]);
            }
            function speed(b) { const k = b / 1024; return k >= 1000 ? [(k / 1024).toFixed(1), "mb/s"] : [k.toFixed(1), "kb/s"]; }

            property int cur: 0
            property bool curSynced: false
            onWaysChanged: {
                if (root.shown && !curSynced && ways.length) {
                    cur = Math.max(0, ways.findIndex(w => w.on));
                    curSynced = true;
                    list.positionViewAtIndex(cur, ListView.Contain);
                }
            }
            property real t: 0
            Behavior on t { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }

            function onOpen() {
                retry.stop();
                retryCount = 0;
                curSynced = ways.length > 0;
                cur = Math.max(0, ways.findIndex(w => w.on));
                if (root.verge && !kindsP.running) kindsP.running = true;
                t = Qt.binding(() => root.shown ? 1 : 0);
                panel.forceActiveFocus();
            }
            Component.onCompleted: if (root.shown) onOpen()

            visible: t > 0
            onVisibleChanged: {
                if (visible) list.positionViewAtIndex(cur, ListView.Contain);
                else if (!root.shown) unloadT.restart();
            }
            Connections {
                target: root
                function onShownChanged() { if (!root.shown && !win.visible) unloadT.restart(); }
            }
            Timer { id: unloadT; interval: 250; onTriggered: if (!root.shown && !win.visible) root.panelAlive = false }

            anchors { left: true; right: true; top: true; bottom: true }
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: root.shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
            WlrLayershell.namespace: "glyph-vpn"

            Rectangle {
                anchors.fill: parent
                color: Theme.isGlass("panels") ? Theme.fade(Theme.bg, 0.42) : Theme.scrim
                opacity: win.t
                MouseArea { anchors.fill: parent; onClicked: root.close() }
            }

            GlassWall {
                id: panelGlass
                active: Theme.isGlass("panels") && win.visible
                screenName: win.screen?.name ?? ""
                screenW: stage.width
                screenH: stage.height
            }

            Stage {
                id: stage

                Rectangle {
                    id: panel
                    x: (stage.width - width) / 2
                    y: (stage.height - height) / 2 - 20 + 24 * (1 - win.t)
                    width: 1040
                    height: 760
                    opacity: win.t
                    radius: Theme.corner(44)
                    color: panelGlass.ready ? "transparent" : Theme.surf("panels", false)
                    border { width: panelGlass.ready ? 0 : 1; color: Theme.rim("panels") }
                    Glass { wall: panelGlass; part: "panels"; rad: panel.radius; rx: panel.x; ry: panel.y; sw: stage.width; sh: stage.height }
                    focus: true
                    MouseArea { anchors.fill: parent }

                    Keys.onPressed: e => {
                        const n = win.ways.length;
                        if ((e.key === Qt.Key_Up || e.key === Qt.Key_K) && n) win.cur = (win.cur + n - 1) % n;
                        else if ((e.key === Qt.Key_Down || e.key === Qt.Key_J) && n) win.cur = (win.cur + 1) % n;
                        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) win.go(win.cur);
                        else if (e.key === Qt.Key_S) root.flip();
                        else if (e.key === Qt.Key_T) win.ping();
                        else if (e.key === Qt.Key_X && root.killable) Theme.state.vpnKill = !Theme.state.vpnKill;
                        else if (e.key === Qt.Key_Tab) win.route((win.mode + 1) % 3);
                        else if (e.key === Qt.Key_Escape) root.close();
                        else return;
                        list.positionViewAtIndex(win.cur, ListView.Contain);
                        e.accepted = true;
                    }

                    // ---- слева: кольцо, пилюли, режим, профиль ----
                    Column {
                        x: 36
                        y: 36
                        width: 340
                        spacing: 16

                        Item {
                            width: 340
                            height: 340
                            Ring { anchors.fill: parent; n: 60; dot: 10; f: root.shown && root.connected ? 1 : 0 }
                            Column {
                                anchors.centerIn: parent
                                Rectangle {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: 18
                                    height: 18
                                    radius: 9
                                    color: root.live ? Theme.accent : Theme.s3
                                    Behavior on color { ColorAnimation { duration: Theme.t } }
                                }
                                Num {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    topPadding: lead + 22
                                    bottomPadding: lead + 16
                                    text: root.connected ? "ON" : "OFF"
                                    font.pixelSize: 120
                                    color: root.connected ? Theme.fg : Theme.mute
                                    Behavior on color { ColorAnimation { duration: Theme.t } }
                                }
                                Lb {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: !root.verge ? "verge sleeps · tap" : root.connected ? `since ${Qt.formatTime(root.since, "hh:mm")}` : "tap to connect"
                                }
                            }
                            TapHandler { onTapped: root.flip() }
                        }
                        Item { width: 1; height: 12 }

                        Row {
                            spacing: 12
                            Pill { on: root.sys; icon: "\u{F059F}"; name: "System"; sub: "proxy"; onClicked: root.press("System Proxy") }
                            Pill { on: root.tun; icon: "\u{F0A60}"; name: "TUN"; sub: "tunnel"; onClicked: root.press("TUN Mode") }
                        }

                        Rectangle {
                            id: modeBox
                            width: 340
                            height: 58
                            radius: Theme.corner(29)
                            color: Theme.tile("panels")
                            readonly property real cw: (width - 12) / 3
                            Rectangle {
                                x: 6 + Math.max(0, win.mode) * modeBox.cw
                                y: 6
                                visible: win.mode >= 0
                                width: modeBox.cw
                                height: 46
                                radius: Theme.corner(23)
                                color: Theme.fg
                                Behavior on x { NumberAnimation { duration: Theme.t; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.glide } }
                            }
                            Row {
                                x: 6
                                y: 6
                                Repeater {
                                    model: win.modeNames
                                    Item {
                                        required property string modelData
                                        required property int index
                                        width: modeBox.cw
                                        height: 46
                                        Lb { anchors.centerIn: parent; text: parent.modelData; px: 11; color: win.mode === parent.index ? Theme.ink : Theme.grey }
                                        TapHandler { onTapped: win.route(parent.index) }
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        visible: root.killable
                        x: 36 + 340 - width
                        y: 36 + 340 - height
                        width: 44
                        height: 44
                        radius: 22
                        color: root.killApplied ? Theme.fg : Theme.tile("panels")
                        Behavior on color { ColorAnimation { duration: Theme.t } }
                        Icon { anchors.centerIn: parent; text: Theme.state.vpnKill ? "\u{F099D}" : "\u{F099E}"; font.pixelSize: 20; color: root.killApplied ? Theme.ink : Theme.fg }
                        MouseArea { anchors.fill: parent; onClicked: Theme.state.vpnKill = !Theme.state.vpnKill }
                    }

                    Column {
                        x: 36
                        anchors { bottom: parent.bottom; bottomMargin: 36 }
                        width: 340
                        spacing: 6
                        Lb { text: "profile"; px: 11 }
                        Lb { width: parent.width; elide: Text.ElideRight; text: win.prof.name || "none"; px: 14; color: Theme.fg }
                        Lb { text: `${win.prof.host ?? "local"}${win.prof.updated ? " · upd " + Qt.locale("en_US").toString(new Date(win.prof.updated * 1000), "d MMM") : ""}`; px: 11 }
                        Item { width: 1; height: 6 }
                        Seg { visible: (win.prof.total ?? 0) > 0; width: parent.width; height: 6; n: 24; f: (win.prof.spent ?? 0) / (win.prof.total || 1) }
                        Lb { text: `${win.bytes(win.prof.spent ?? 0)} of ${win.prof.total ? win.bytes(win.prof.total) : "∞"} spent`; px: 11 }
                    }

                    // ---- справа: скорость, трафик, узлы ----
                    Item {
                        x: 420
                        y: 36
                        width: parent.width - x - 36
                        height: parent.height - 72

                        Column {
                            id: rcol
                            width: parent.width
                            spacing: 12

                            Row {
                                spacing: 56
                                Stat { k: `↓ in · ${win.downSpd[1]}`; v: win.downSpd[0] }
                                Stat { k: `↑ out · ${win.upSpd[1]}`; v: win.upSpd[0] }
                            }
                            Item { width: 1; height: 14 }

                            Item {
                                width: parent.width
                                height: tl.height
                                Lb { id: tl; text: "traffic · in / out · live" }
                                Lb { anchors.right: parent.right; text: `${win.links} connections`; color: Theme.fg }
                            }
                            Row {
                                id: mx
                                width: parent.width
                                spacing: 4
                                readonly property real d: (width - 49 * spacing) / 50
                                readonly property color offColor: Theme.isGlass("panels") ? Theme.fade(Theme.fg, 0.14) : Theme.s2
                                Repeater {
                                    model: 50
                                    Column {
                                        id: mcol
                                        required property int index
                                        readonly property var col: win.cols[index] ?? [0, 0]
                                        spacing: 4
                                        Repeater {
                                            model: 10
                                            Rectangle {
                                                required property int index
                                                readonly property int lv: index < 5 ? 5 - index : index - 4
                                                readonly property int h: mcol.col[index < 5 ? 0 : 1]
                                                width: mx.d
                                                height: mx.d
                                                radius: mx.d / 2
                                                color: lv === h ? Theme.fg : lv < h ? Theme.grey : mx.offColor
                                            }
                                        }
                                    }
                                }
                            }
                            Item { width: 1; height: 14 }

                            Item {
                                width: parent.width
                                height: nl.height
                                Lb { id: nl; text: `nodes · ${win.group}` }
                                Lb {
                                    anchors.right: parent.right
                                    text: win.pinging ? "testing ···" : "test latency"
                                    color: win.pinging ? Theme.grey : Theme.fg
                                    TapHandler { onTapped: win.ping() }
                                }
                            }
                        }

                        ListView {
                            id: list
                            anchors { top: rcol.bottom; topMargin: 4; bottom: parent.bottom; left: parent.left; right: parent.right }
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            model: win.ways.length
                            delegate: Rectangle {
                                id: row
                                required property int index
                                readonly property var w: win.ways[index] ?? {}
                                readonly property bool on: !!w.on
                                width: list.width
                                height: 52
                                radius: Theme.corner(26)
                                color: on ? Theme.fg : index === win.cur ? Theme.tile("panels") : Theme.fade(Theme.s2, 0)
                                Behavior on color { ColorAnimation { duration: Theme.t } }

                                Num {
                                    id: cc
                                    x: 20
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 50
                                    text: row.w.cc ?? ""
                                    font.pixelSize: 26
                                    color: row.on ? Theme.ink : Theme.fg
                                }
                                Column {
                                    anchors { left: cc.right; leftMargin: 10; right: ping.left; rightMargin: 16; verticalCenter: parent.verticalCenter }
                                    Text {
                                        width: parent.width
                                        elide: Text.ElideRight
                                        text: row.w.name ?? ""
                                        textFormat: Text.PlainText
                                        font { family: Theme.ui; pixelSize: 16; weight: Font.DemiBold }
                                        color: row.on ? Theme.ink : Theme.fg
                                    }
                                    Lb {
                                        width: parent.width
                                        visible: !!row.w.sub
                                        elide: Text.ElideRight
                                        text: row.w.sub ?? ""
                                        px: 10
                                        color: row.on ? Theme.ink : Theme.grey
                                        opacity: row.on ? 0.6 : 1
                                    }
                                }
                                Row {
                                    id: ping
                                    anchors { right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter }
                                    spacing: 12
                                    Seg {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 54
                                        height: 6
                                        n: 5
                                        f: row.w.ms > 0 ? Math.max(0.2, 1 - row.w.ms / 500) : 0
                                        on: row.on ? Theme.ink : Theme.fg
                                        off: row.on ? Theme.fade(Theme.ink, 0.2) : Theme.s3
                                    }
                                    Lb {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 64
                                        horizontalAlignment: Text.AlignRight
                                        text: win.pinging && row.w.ms !== 0 ? "···" : row.w.ms ? `${row.w.ms} ms` : "—"
                                        px: 11
                                        color: row.on ? Theme.ink : Theme.grey
                                    }
                                }
                                TapHandler { onTapped: { win.cur = row.index; win.go(row.index); } }
                            }
                        }
                        Lb { visible: !win.ways.length; anchors.centerIn: list; text: root.verge ? "no nodes" : "clash verge sleeps" }
                    }
                }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: panel.y + panel.height + 30
                    opacity: win.t
                    spacing: 34
                    Repeater {
                        model: ["↑↓ node", "↵ connect", "s tunnel", "t ping", "tab route", ...(root.killable ? ["x kill switch"] : []), "esc close"]
                        Lb { required property string modelData; text: modelData }
                    }
                }
            }
        }
    }

    component Pill: Rectangle {
        id: pill
        property bool on
        property string icon
        property string name
        property string sub
        signal clicked
        width: 164
        height: 76
        radius: Theme.corner(38)
        color: on ? Theme.fg : Theme.tile("panels")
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
            anchors { left: pi.right; leftMargin: 12; right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
            Text { text: pill.name; font { family: Theme.ui; pixelSize: 16; weight: Font.DemiBold } color: pill.on ? Theme.ink : Theme.fg }
            Text {
                width: parent.width
                elide: Text.ElideRight
                text: pill.sub
                font { family: Theme.mono; pixelSize: 11; letterSpacing: 0.9; capitalization: Font.AllUppercase }
                color: pill.on ? Theme.ink : Theme.fg
                opacity: 0.6
            }
        }
        TapHandler { onTapped: pill.clicked() }
    }
    component Stat: Column {
        property string k
        property string v
        width: 264
        Lb { text: parent.k }
        Num { topPadding: lead + 10; text: parent.v; font.pixelSize: 80 }
    }
}
