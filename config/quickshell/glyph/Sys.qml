pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Services.Pipewire
import Quickshell.Services.SystemTray
import Quickshell.Wayland
import qs.services
import qs.settings

// то, что трогают бар, быстрые настройки, Glyph и лок: звук, яркость, раскладка, запись, ночник, авиарежим, кофеин, vpn
Singleton {
    id: root

    // deck (панель снизу) открыта — SysStats нужен подробный опрос, как на пустом воркспейсе (Home)
    property bool deckOpen: false
    // пикер обоев открыт — дом меняет обои сразу, без волны: её уже показал пикер
    property bool wallOpen: false

    // ---- звук ----
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var mic: Pipewire.defaultAudioSource
    PwObjectTracker { objects: [root.sink, root.mic] }
    readonly property real vol: sink?.audio?.volume ?? 0
    readonly property bool muted: sink?.audio?.muted ?? true
    readonly property bool micOn: !(mic?.audio?.muted ?? true)
    function setVol(v) {
        if (!sink?.audio) return;
        sink.audio.muted = false;
        sink.audio.volume = Math.max(0, Math.min(1, v));
    }
    // микрофон кто-то слушает — центр знака в баре краснеет
    PwNodeLinkTracker { id: micUse; node: root.mic }
    readonly property bool live: rec || micUse.linkGroups.length > 0

    // ---- яркость: общий с demonshot Backlight (устройство ищет brightnessctl) ----
    readonly property real bri: Backlight.value
    readonly property bool hasBri: !!Backlight.dev // нет подсветки (ПК с монитором) — регуляторов яркости нет
    function setBri(v) { Backlight.set(v); }
    Binding { target: Backlight; property: "steps"; value: Theme.state.briSteps }

    // ---- раскладка: старт — main-клавиатура из hyprctl, дальше событие activelayout ----
    property string kbd: ""
    property string mainKbdName: ""
    property var keyboardLayouts: []
    property var capsLock: null
    property var numLock: null
    property var kbdLocks: ({})
    signal keyboardLockChanged(string key, bool enabled)
    function refreshKeyboard() { keyboardRead.restart(); }
    Timer { id: keyboardRead; interval: 30; onTriggered: if (!keyboard.running) keyboard.running = true; else restart() }
    Process {
        id: keyboard
        running: true
        command: ["hyprctl", "devices", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                let keys;
                try { keys = JSON.parse(text).keyboards; } catch (e) { return; }
                const main = keys?.find(k => k.main) ?? keys?.[0];
                const layouts = main?.layout?.split(",") ?? [];
                const variants = main?.variant?.split(",") ?? [];
                root.keyboardLayouts = layouts.map((layout, i) => variants[i] ? `${layout} (${variants[i]})` : layout).filter(Boolean);
                if (!main) return;
                root.mainKbdName = main.name ?? "";
                if (!root.kbd) root.kbd = main.active_keymap ?? "";
                const prev = root.kbdLocks;
                const next = {};
                let capsEvent = null;
                let numEvent = null;
                for (const k of keys) {
                    if (!k?.name) continue;
                    const c = k.capsLock ?? null;
                    const n = k.numLock ?? null;
                    next[k.name] = { caps: c, num: n };
                    const old = prev[k.name];
                    if (old) {
                        if (old.caps !== null && c !== null && old.caps !== c) capsEvent = c;
                        if (old.num !== null && n !== null && old.num !== n) numEvent = n;
                    }
                }
                root.kbdLocks = next;
                root.capsLock = capsEvent !== null ? capsEvent : (main.capsLock ?? null);
                root.numLock = numEvent !== null ? numEvent : (main.numLock ?? null);
                if (capsEvent !== null) root.keyboardLockChanged("Caps Lock", capsEvent);
                if (numEvent !== null) root.keyboardLockChanged("Num Lock", numEvent);
            }
        }
    }
    Connections {
        target: Hyprland
        function onRawEvent(e) {
            if (e.name !== "activelayout") return;
            const comma = e.data.indexOf(",");
            const dev = comma >= 0 ? e.data.slice(0, comma) : "";
            if (!root.mainKbdName || dev === root.mainKbdName) root.kbd = e.data.slice(comma + 1);
        }
    }
    readonly property string layout: kbd.slice(0, 2).toLowerCase() // "English (US)" → en

    // ---- сеть: подключённый Wi-Fi (общий для Quick и Vpn, чтобы Quick не пришлось держать загруженным ради Vpn) ----
    readonly property var wifiDev: Networking.devices.values.find(d => d.type === DeviceType.Wifi) ?? null
    readonly property var wifiNet: wifiDev?.networks?.values?.find(n => n.connected) ?? null

    // ---- запись и авиарежим: без вечного 3с polling в простое.
    // Запись: опрашиваем pgrep -f только пока rec === true + проверяем при открытии Quick и по маркеру $XDG_RUNTIME_DIR/glyph-rec
    // (его трогают toggleRec, Shot и бинд functions.lua). Не pgrep -x: имя gpu-screen-recorder > 15 байт, comm в Linux обрезается.
    // Авиарежим: при старте один раз, при открытии Quick и смене радиомодулей ----
    property bool rec: false
    readonly property bool night: Rules.store.night
    property bool air: false
    readonly property string recMarker: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/glyph-rec"
    readonly property string recPattern: "^([^[:space:]]*/)?gpu-screen-recorder([[:space:]]|$)"
    function refreshRec() { if (!recPoll.running) recPoll.running = true; }
    function refreshAir() { if (!airPoll.running) airPoll.running = true; }
    function refreshStatus() { refreshRec(); refreshAir(); }
    FileView {
        path: root.recMarker
        preload: false
        watchChanges: true
        printErrors: false
        onFileChanged: recDebounce.restart()
    }
    Timer { id: recDebounce; interval: 180; onTriggered: root.refreshRec() }
    Process {
        id: recPoll
        running: true
        command: ["pgrep", "-f", root.recPattern]
        onExited: code => root.rec = code === 0
    }
    Timer { running: root.rec; repeat: true; interval: 2000; onTriggered: root.refreshRec() }
    Process {
        id: airPoll
        running: true
        command: ["sh", "-c", "rfkill -rno SOFT 2>/dev/null | awk 'NF{a=1; if($1!=\"blocked\") u=1} END{if(a && !u) print \"air\"}'"]
        stdout: StdioCollector { onStreamFinished: root.air = text.includes("air") }
    }
    Timer { id: airCheckT; interval: 400; onTriggered: root.refreshAir() }
    Connections {
        target: Networking
        function onWifiEnabledChanged() { airCheckT.restart(); }
    }

    function sh(c) { Quickshell.execDetached(["sh", "-c", c]); }
    // настройки записи из Theme.state (quick/Rec) → флаги gpu-screen-recorder; их же берёт скриншотилка
    readonly property var recFps: [30, 60, 120]
    function recArgs() {
        const st = Theme.state;
        const a = ["", "default_output", "default_input", "default_output|default_input"][st.recAudio];
        return `-f ${st.recFps} -q ${["medium", "high", "very_high", "ultra"][st.recQuality]} -cursor ${st.recCursor ? "yes" : "no"}` + (a ? ` -a "${a}"` : "");
    }
    // второй раз — стоп. Область — slurp; отменили выбор — gsr не стартует, rec остаётся false до реального старта
    function toggleRec() {
        const area = !!Theme.state.recArea;
        const mon = Hyprland.focusedMonitor?.name ?? "screen";
        const pick = area
            ? `r="$(slurp -f %wx%h+%x+%y)" || exit 0; set -- -w region -region "$r"`
            : `set -- -w "$3"`;
        Quickshell.execDetached(["sh", "-c",
            `d="$(xdg-user-dir VIDEOS 2>/dev/null || echo "$HOME/Videos")"; mkdir -p "$d"; `
            + `if pkill -INT -f "$2"; then i=0; while pgrep -f "$2" >/dev/null && [ $i -lt 50 ]; do sleep 0.1; i=$((i+1)); done; : > "$1"; exit; fi; `
            + `command -v gpu-screen-recorder >/dev/null || { notify-send -a Glyph "Recording" "gpu-screen-recorder not installed"; exit 1; }; `
            + `${pick}; `
            + `gpu-screen-recorder "$@" ${recArgs()} -o "$d/rec-$(date +%F_%H-%M-%S).mp4" & sleep 0.15; : > "$1"; wait; : > "$1"`,
            "sh", recMarker, recPattern, mon]);
        if (rec) {
            rec = false;
            recSyncT.stop();
        } else if (!area) {
            rec = true;
            recSyncT.restart();
        }
    }
    Timer { id: recSyncT; interval: 600; onTriggered: root.refreshRec() }
    function toggleNight() { Rules.store.night = !night; Rules.night(); }
    function toggleAir() { Quickshell.execDetached(["rfkill", air ? "unblock" : "block", "all"]); air = !air; airCheckT.restart(); }
    function toggleMic() { if (mic?.audio) mic.audio.muted = !mic.audio.muted; }

    // ---- наушники Nothing / CMF: шумодав и заряд через ./ear (их RFCOMM-протокол). Спрашиваем при открытии быстрых настроек.
    // не Nothing с похожим именем (Samsung Buds Pro и т.п.) отсекаются по exit code 2 (SDP) и лимиту попыток ----
    readonly property var buds: Bluetooth.devices.values.find(d => d.connected && /^(nothing|cmf|ear)\b|^(buds|neckband) pro$/i.test(d.deviceName || d.name)) ?? null
    property var ear: null // {mode?, l, r, case?} или {mode?, bat} у полноразмерных и шейных
    readonly property var earBat: ["bat", "l", "r", "case"].filter(k => ear?.[k] !== undefined)
    property var earIgnore: ({})
    property int earTries: 0
    onBudsChanged: { ear = null; earNext = null; earTries = 0; earRetry.interval = 2000; }
    Timer {
        id: earRetry
        interval: 2000
        repeat: true
        running: !!root.buds && !root.ear && !root.earIgnore[root.buds.address] && root.earTries < 5
        onTriggered: {
            root.earTries++;
            interval = Math.min(8000, 2000 * root.earTries);
            root.earRun([]);
        }
    }
    // режимы по модели — как в BudsLink (deviceConfigs). Кого нет в списке — полный набор: у остальных Ear, CMF, Headphone он такой
    readonly property var ancModes: {
        const n = buds?.deviceName || buds?.name || "";
        if (/ear \(open\)$/i.test(n)) return [];
        if (/ear \(stick\)$/i.test(n)) return [[1, "off"], [4, "on"]];
        if (/^cmf buds( 2a| neo)?$/i.test(n)) return [[5, "off"], [7, "transp"], [4, "on"]];
        if (/ear \(1\)$/i.test(n)) return [[5, "off"], [7, "transp"], [3, "low"], [1, "high"]];
        if (/buds pro$/i.test(n)) return [[5, "off"], [7, "transp"], [3, "low"], [2, "mid"], [1, "high"]];
        return [[5, "off"], [7, "transp"], [3, "low"], [2, "mid"], [1, "high"], [4, "auto"]];
    }
    property var earNext: null
    function earRun(a) {
        if (!buds || earIgnore[buds.address]) return;
        const c = [Quickshell.shellPath("ear"), buds.address, ...a];
        if (earP.running) earNext = c;
        else { earP.command = c; earP.running = true; }
    }
    function setAnc(m) { ear = Object.assign({}, ear, { mode: m }); earRun(["mode", m]); }
    Process {
        id: earP
        stdout: StdioCollector {
            onStreamFinished: {
                if (earP.command[1] !== root.buds?.address) return;
                if (!text.trim()) return;
                try {
                    root.ear = JSON.parse(text);
                    root.earTries = 0;
                } catch (e) {}
            }
        }
        onExited: code => {
            const addr = earP.command[1];
            if (code === 2 && addr) root.earIgnore = Object.assign({}, root.earIgnore, { [addr]: true });
            const next = root.earNext;
            root.earNext = null;
            if (next && next[1] === root.buds?.address && !root.earIgnore[next[1]]) exec(next);
        }
    }

    // ---- Bluetooth сам не переподключает устройства, когда адаптер включили обратно (пилюля, авиарежим, rfkill).
    // BlueZ сначала рвёт соединения и только потом гасит адаптер (Connected:false за 40–90 мс до Powered:false), так что
    // снимок в момент выключения пуст. Поэтому список подключённых пишем с задержкой: выключение её отменяет, и в
    // btResume остаётся то, что было до. Отключил сам или наушники убрали в кейс — через полсекунды список это примет ----
    readonly property var btOn: Bluetooth.devices.values.filter(d => d.connected).map(d => d.address)
    property var btResume: []
    onBtOnChanged: btKeep.restart()
    Timer { id: btKeep; interval: 500; running: true; onTriggered: if (Bluetooth.defaultAdapter?.enabled && !btResumeT.running) root.btResume = root.btOn }
    Connections {
        target: Bluetooth.defaultAdapter
        function onEnabledChanged() {
            airCheckT.restart();
            if (Bluetooth.defaultAdapter?.enabled) btResumeT.restart();
            else { btKeep.stop(); btResumeT.stop(); }
        }
    }
    // адаптеру нужно время после включения
    Timer { id: btResumeT; interval: 1500; onTriggered: { for (const d of Bluetooth.devices.values) if (root.btResume.includes(d.address) && !d.connected) d.connect(); } }

    // ---- кофеин: не спать. Создаём окно и QSGRenderThread только пока caffeine включён ----
    property bool caffeine: false
    LazyLoader {
        active: root.caffeine
        component: PanelWindow {
            id: cafWin
            implicitWidth: 1
            implicitHeight: 1
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.namespace: "glyph-caffeine"
            mask: Region {}
            IdleInhibitor { enabled: root.caffeine; window: cafWin }
        }
    }

    // ---- vpn: clash verge через пункты его трея, как договор в demonshot.
    // ponytail: подписи английские (language: en в verge); другой язык — поменять строки ----
    readonly property var verge: SystemTray.items.values.find(i => i.title === "clash-verge" || i.id.includes("clash-verge")) ?? null
    QsMenuOpener { id: vmenu; menu: root.verge?.menu ?? null }
    readonly property var vpnItems: ["System Proxy", "TUN Mode"]
    function vpnItem(l) { return vmenu.children.values.find(e => e.text.startsWith(l)) ?? null; }
    readonly property bool vpn: vpnItems.some(l => vpnItem(l)?.checkState === Qt.Checked)
    property var queue: []
    function toggleVpn() {
        if (!verge) return Quickshell.execDetached(["clash-verge"]); // спит — разбудить
        queue = vpn ? vpnItems.filter(l => vpnItem(l)?.checkState === Qt.Checked) : vpnItems;
        presser.start();
    }
    // verge пересобирает меню после каждого нажатия — по одному
    Timer {
        id: presser
        interval: 350
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            const [l, ...rest] = root.queue;
            root.queue = rest;
            if (l) root.vpnItem(l)?.triggered();
            if (!rest.length) stop();
        }
    }
}
