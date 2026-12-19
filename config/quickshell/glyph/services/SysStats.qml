pragma Singleton

import Quickshell
import Quickshell.Io
import QtQuick

// система из /proc и sysfs раз в 2 с:
// cat — только общая загрузка cpu (1-я строка /proc/stat) для RunCat;
// home — cpu, mem и (если виджеты включены) gpu/disk для пустого рабочего стола;
// detailed — полный опрос (ядра, load, cpuTemp, gpu, сеть, uptime) для Deck; perf — частота и топ процессов
Singleton {
    id: root

    property bool detailed: false
    property bool home: false
    property bool homeGpu: false
    property bool homeDisk: false
    property bool perf: false
    property bool cat: false

    property real cpu: 0          // 0…1
    property var cores: []        // 0…1 по ядрам
    property real cpuTemp: 0      // °C
    property real cpuFreq: 0      // GHz, среднее
    property string load: ""
    property real mem: 0          // 0…1
    property real memUsed: 0      // GiB
    property real memTotal: 0
    property real swapUsed: 0
    property real cache: 0
    property real gpu: 0          // 0…1
    property real gpuTemp: 0
    property real vramUsed: 0     // GiB
    property real vramTotal: 0
    property var disks: []        // [{ mount, used 0…1, size }]
    property string iface: ""
    property real rx: 0           // байт/с
    property real tx: 0
    property var procs: []        // [[имя, %cpu], …]
    property real uptime: 0       // с

    property var prev: ({})
    property var prevNet: [[0, 0], 0] // [[rx, tx], мс]
    property double _lastDf: 0

    function read(f) { f.reload(); return f.text(); }
    function num(f) { return parseFloat(read(f)) || 0; }
    function sampleUptime() { root.uptime = parseFloat(root.read(up)) || 0; }

    FileView { id: stat; path: "/proc/stat"; blockAllReads: true; preload: false }
    FileView { id: meminfo; path: "/proc/meminfo"; blockAllReads: true; preload: false }
    FileView { id: loadavg; path: "/proc/loadavg"; blockAllReads: true; preload: false }
    FileView { id: up; path: "/proc/uptime"; blockAllReads: true; preload: false }
    FileView { id: cpuinfo; path: "/proc/cpuinfo"; blockAllReads: true; preload: false }
    FileView { id: netdev; path: "/proc/net/dev"; blockAllReads: true; preload: false }
    FileView { id: route; path: "/proc/net/route"; blockAllReads: true; preload: false }
    // gpu и датчики не зашиты: наличие nvidia определяем через sysfs (не будит спящую dGPU через nvidia-smi -L!);
    // иначе первая карта drm с gpu_busy_percent (amdgpu). Ничего не нашлось — нули
    property string gpuType: ""   // "nvidia" | "drm" | ""
    property string card: ""      // /sys/class/drm/cardN/device
    property string gpuDev: ""    // pci-устройство карты в sysfs: power/runtime_status — спит ли
    property string gpuHwmon: ""
    property var hwmons: ({})     // hwmonN по имени датчика
    function hwmon(names) { const n = names.find(n => root.hwmons[n]); return n ? root.hwmons[n] + "/temp1_input" : ""; }

    FileView { id: gpuBusy; path: root.card ? root.card + "/gpu_busy_percent" : ""; blockAllReads: true; preload: false; printErrors: false }
    FileView { id: vramUsedF; path: root.card ? root.card + "/mem_info_vram_used" : ""; blockAllReads: true; preload: false; printErrors: false }
    FileView { id: vramTotalF; path: root.card ? root.card + "/mem_info_vram_total" : ""; blockAllReads: true; preload: false; printErrors: false }
    FileView { id: gpuTempF; path: root.gpuHwmon ? root.gpuHwmon + "/temp1_input" : ""; blockAllReads: true; preload: false; printErrors: false }
    FileView { id: cpuTempF; path: root.hwmon(["k10temp", "coretemp", "zenpower", "cpu_thermal"]); blockAllReads: true; preload: false; printErrors: false }
    FileView { id: gpuPm; path: root.gpuDev ? root.gpuDev + "/power/runtime_status" : ""; blockAllReads: true; preload: false; printErrors: false }

    Process {
        running: true
        command: ["sh", "-c", `for h in /sys/class/hwmon/hwmon*; do [ -r "$h/name" ] && printf 'hwmon\\t%s\\t%s\\n' "$(cat "$h/name")" "$h"; done
nv=$(ls -d /sys/bus/pci/drivers/nvidia/*:* 2>/dev/null | head -1)
[ -n "$nv" ] && command -v nvidia-smi >/dev/null && printf 'nvidia\\t%s\\n' "$nv"
for c in /sys/class/drm/card*/device; do [ -e "$c/gpu_busy_percent" ] && { printf 'card\\t%s\\t%s\\n' "$c" "$(ls -d "$c"/hwmon/hwmon* 2>/dev/null | head -1)"; break; }; done`]
        stdout: StdioCollector {
            onStreamFinished: {
                const m = {};
                for (const l of text.trim().split("\n")) {
                    if (!l) continue;
                    const [k, a, b] = l.split("\t");
                    if (k === "hwmon") m[a] = b;
                    else if (k === "nvidia") { root.gpuType = "nvidia"; root.gpuDev = a ?? ""; }
                    else if (k === "card" && root.gpuType !== "nvidia") { root.gpuType = "drm"; root.card = root.gpuDev = a; root.gpuHwmon = b ?? ""; }
                }
                root.hwmons = m;
            }
        }
    }
    Process {
        id: nvidia
        command: ["nvidia-smi", "--query-gpu=utilization.gpu,temperature.gpu,memory.used,memory.total", "--format=csv,noheader,nounits"]
        stdout: StdioCollector {
            onStreamFinished: {
                const line = text.trim().split("\n")[0];
                if (!line) return;
                const [u, t, used, total] = line.split(",").map(Number);
                if (!isNaN(u)) root.gpu = u / 100;
                if (!isNaN(t)) root.gpuTemp = t;
                if (!isNaN(used)) root.vramUsed = used / 1024;
                if (!isNaN(total)) root.vramTotal = total / 1024;
            }
        }
    }

    Process {
        id: df
        command: ["df", "-B1", "--output=target,used,size", "/", "/home"]
        stdout: StdioCollector {
            onStreamFinished: {
                const seen = {};
                root.disks = text.trim().split("\n").slice(1).map(l => l.trim().split(/\s+/))
                    .filter(([m, u, s]) => s && !seen[u + s] && (seen[u + s] = true))
                    .map(([m, u, s]) => ({ mount: m === "/" ? "root" : m.slice(1), used: u / s, size: +s }));
            }
        }
    }

    Process {
        id: ps
        command: ["ps", "-eo", "comm,%cpu", "--sort=-%cpu", "--no-headers"]
        stdout: StdioCollector {
            onStreamFinished: root.procs = text.trim().split("\n").map(l => {
                const m = l.trim().match(/^(.*?)\s+([\d.]+)$/);
                return m ? [m[1], +m[2]] : [l, 0];
            }).filter(p => p[0] !== "ps").slice(0, 4)
        }
    }

    function maybeDf() {
        if (!(root.detailed || (root.home && root.homeDisk))) return;
        const now = Date.now();
        if (now - root._lastDf < 60000 && root.disks.length) return;
        root._lastDf = now;
        if (!df.running) df.running = true;
    }
    onDetailedChanged: if (detailed) { maybeDf(); if (root.home || root.cat) sample(); }
    onHomeChanged: if (home) { maybeDf(); if (root.cat && !root.detailed) sample(); }
    onHomeGpuChanged: if (homeGpu && root.home && !root.detailed) sample()
    onHomeDiskChanged: if (homeDisk) maybeDf()

    Timer {
        interval: 2000
        running: root.detailed || root.home || root.cat
        repeat: true
        triggeredOnStart: true
        onTriggered: root.sample()
    }

    function sample() {
        const full = root.detailed;
        const needHome = root.home || full;

        // cpu: в режиме cat читаем только первую строку /proc/stat и сразу выходим
        const rawStat = root.read(stat);
        if (!full) {
            const nl = rawStat.indexOf("\n");
            const first = nl > 0 ? rawStat.slice(0, nl) : rawStat;
            if (first.startsWith("cpu ")) {
                const p = first.trim().split(/\s+/);
                let total = 0;
                for (let i = 1; i < p.length; i++) total += +p[i] || 0;
                const idle = (+p[4] || 0) + (+p[5] || 0);
                const o = root.prev.cpu ?? [idle, total];
                root.cpu = total > o[1] ? 1 - (idle - o[0]) / (total - o[1]) : 0;
                root.prev.cpu = [idle, total];
            }
            if (!needHome) return;
        } else {
            const next = {}, cores = [];
            for (const l of rawStat.split("\n")) {
                if (!l.startsWith("cpu")) break;
                const p = l.trim().split(/\s+/);
                let total = 0;
                for (let i = 1; i < p.length; i++) total += +p[i] || 0;
                const idle = (+p[4] || 0) + (+p[5] || 0);
                const o = root.prev[p[0]] ?? [idle, total];
                const u = total > o[1] ? 1 - (idle - o[0]) / (total - o[1]) : 0;
                next[p[0]] = [idle, total];
                if (p[0] === "cpu") root.cpu = u; else cores.push(u);
            }
            root.prev = next;
            root.cores = cores;
        }

        // meminfo: без regex на каждую из 50 строк, выходим как только нашли 5 нужных полей
        let mTot = 0, mAv = 0, sTot = 0, sFree = 0, cached = 0, found = 0;
        for (const l of root.read(meminfo).split("\n")) {
            const c = l.indexOf(":");
            if (c < 0) continue;
            const k = l.slice(0, c);
            if (k === "MemTotal") { mTot = parseInt(l.slice(c + 1)) / 1048576; found++; }
            else if (k === "MemAvailable") { mAv = parseInt(l.slice(c + 1)) / 1048576; found++; }
            else if (k === "Cached") { cached = parseInt(l.slice(c + 1)) / 1048576; found++; }
            else if (k === "SwapTotal") { sTot = parseInt(l.slice(c + 1)) / 1048576; found++; }
            else if (k === "SwapFree") { sFree = parseInt(l.slice(c + 1)) / 1048576; found++; }
            if (found === 5) break;
        }
        if (mTot > 0) {
            root.memTotal = mTot;
            root.memUsed = mTot - mAv;
            root.mem = root.memUsed / mTot;
            root.swapUsed = sTot - sFree;
            root.cache = cached;
        }

        // gpu: для Home только если включён виджет gpu/system; для Deck — всегда
        if ((full || root.homeGpu) && root.gpuType) {
            // спящую дискретку гибридного ноутбука опрос будит, и с опросом раз в 2 с она уже не засыпает (nvidia-smi — точно).
            // Спит — значит, простаивает: 0, карту не трогаем
            if (root.gpuDev && root.read(gpuPm).startsWith("suspend")) { root.gpu = 0; root.gpuTemp = 0; }
            else if (root.gpuType === "nvidia") { if (!nvidia.running) nvidia.running = true; }
            else if (root.gpuType === "drm") {
                root.gpu = root.num(gpuBusy) / 100;
                root.gpuTemp = root.num(gpuTempF) / 1000;
                if (full) {
                    root.vramUsed = root.num(vramUsedF) / 1073741824;
                    root.vramTotal = root.num(vramTotalF) / 1073741824;
                }
            }
        }

        if (!full) return;

        root.uptime = parseFloat(root.read(up)) || 0;
        root.load = root.read(loadavg).split(" ").slice(0, 3).join(" ");
        root.cpuTemp = root.num(cpuTempF) / 1000;

        // сеть: интерфейс маршрута по умолчанию
        const r = root.read(route).split("\n").find(l => l.split("\t")[1] === "00000000");
        const nextIface = r ? r.split("\t")[0] : "";
        if (nextIface !== root.iface) {
            root.iface = nextIface;
            root.prevNet = [[0, 0], 0];
            root.rx = 0;
            root.tx = 0;
        }
        if (root.iface) {
            const line = root.read(netdev).split("\n").find(l => l.trim().startsWith(root.iface + ":"));
            if (line) {
                const f = line.split(":")[1].trim().split(/\s+/).map(Number), now = Date.now();
                const [px, pt] = root.prevNet, dt = (now - pt) / 1000;
                if (pt && dt > 0 && f[0] >= px[0] && f[8] >= px[1]) {
                    root.rx = (f[0] - px[0]) / dt;
                    root.tx = (f[8] - px[1]) / dt;
                }
                root.prevNet = [[f[0], f[8]], now];
            }
        }

        if (root.perf) top();
    }

    // частота и процессы — только Performance; открыли вкладку — сразу, не ждать тика
    onPerfChanged: if (perf) top()
    function top() {
        const mhz = root.read(cpuinfo).match(/cpu MHz\s*:\s*[\d.]+/g) ?? [];
        root.cpuFreq = mhz.reduce((a, l) => a + parseFloat(l.split(":")[1]), 0) / Math.max(1, mhz.length) / 1000;
        if (!ps.running) ps.running = true;
    }

    function rate(b) {
        return b > 1048576 ? (b / 1048576).toFixed(1) + " mb/s" : Math.round(b / 1024) + " kb/s";
    }
}
