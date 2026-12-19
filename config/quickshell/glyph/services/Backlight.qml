pragma Singleton

import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick

// подсветка экрана, как в caelestia — устройство не зашито: то, что берёт brightnessctl по умолчанию (первое backlight).
// Значение — из sysfs: inotify на нём молчит, но запись в brightness шлёт uevent change — ждём его от udev, а не опрашиваем.
// Нет подсветки (настольный ПК) — dev пустой, value 0. ponytail: внешние мониторы по DDC (ddcutil, как у caelestia) — нет
Singleton {
    id: root

    property string dev: ""       // /sys/class/backlight/<имя>
    property string devName: ""
    property int maxVal: 0
    property real value: 0        // 0…1
    property int steps: 20        // делений шкалы для клавиш; glyph ставит из настроек (Sys)
    signal moved()                // каждый uevent, даже если значение то же (клавиша на максимуме) — для OSD

    function read() {
        if (!dev || !maxVal) return;
        cur.reload();
        const v = parseInt(cur.text());
        if (!isNaN(v)) value = v / maxVal;
    }
    // value ставим сразу; записи коалесируем в один Process (как earP/earNext), чтобы драг слайдера не плодил 120 форков/с
    property int pendingRaw: -1
    function set(v) {
        if (!maxVal || !devName) return;
        const raw = Math.round(Math.max(0.01, Math.min(1, v)) * maxVal);
        value = raw / maxVal;
        sync.restart();
        if (setter.running) pendingRaw = raw;
        else { setter.command = ["brightnessctl", "-q", "-d", devName, "set", String(raw)]; setter.running = true; }
    }
    Process {
        id: setter
        onExited: {
            if (root.pendingRaw >= 0 && root.devName) {
                const raw = root.pendingRaw;
                root.pendingRaw = -1;
                sync.restart();
                setter.exec(["brightnessctl", "-q", "-d", root.devName, "set", String(raw)]);
            }
        }
    }
    // клавиши: steps делений по корню 4-й степени (20 — как у brightnessctl -e4 5%), внизу шкалы мельче. Шаг от ближайшего
    // деления, а не от value: иначе дробная ошибка копится (вверх до 399998 вместо 400000)
    function step(d) {
        set(Math.pow(Math.max(0, Math.min(steps, Math.round(Math.pow(value, 0.25) * steps) + d)) / steps, 4));
        moved();
    }
    Timer { id: sync; interval: 300; onTriggered: if (!setter.running) root.read() }
    GlobalShortcut { appid: "shell"; name: "briUp"; description: "brightness +"; onPressed: root.step(1) }
    GlobalShortcut { appid: "shell"; name: "briDown"; description: "brightness −"; onPressed: root.step(-1) }

    FileView { id: cur; path: root.dev ? root.dev + "/brightness" : ""; blockAllReads: true; preload: false; printErrors: false }

    // brightnessctl -m: «имя,класс,текущее,процент,максимум» — сразу берём current и max без лишнего FileView
    Process {
        running: true
        command: ["brightnessctl", "-m", "-c", "backlight", "info"]
        stdout: StdioCollector {
            onStreamFinished: {
                const parts = text.trim().split(",");
                const name = parts[0];
                const curVal = parseInt(parts[2]);
                const maxV = parseInt(parts[4]);
                if (!name || !(maxV > 0)) return;
                root.devName = name;
                root.maxVal = maxV;
                root.dev = "/sys/class/backlight/" + name;
                if (!isNaN(curVal)) root.value = curVal / maxV;
                else root.read();
            }
        }
    }
    Process {
        running: !!root.dev
        command: ["udevadm", "monitor", "--udev", "--subsystem-match=backlight"]
        stdout: SplitParser { onRead: l => { if (l.includes(" change ") && !sync.running) { root.read(); root.moved(); } } }
    }
}
