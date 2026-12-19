import QtQuick
import Quickshell
import Quickshell.Io
import qs

Scope {
    id: root

    property string directory: ""
    property bool enabled: true
    property bool active: false
    readonly property var deadlines: Theme.state.noteReminders
    readonly property bool anyDeadlines: Object.keys(root.deadlines).length > 0
    readonly property bool hasDeadlines: root.directory !== "" && root.anyDeadlines
    property double now: Date.now()
    property bool _ticking: false

    function ensureDirectory() {
        if (enabled && !directory && anyDeadlines && !dirProc.running) dirProc.running = true;
    }

    Process {
        id: dirProc
        command: ["python3", Quickshell.shellPath("note/notes.py"), "directory"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const d = JSON.parse(text);
                    if (typeof d === "string" && d) root.directory = d;
                } catch (_) {}
            }
        }
    }

    function pending(name) { return !!name && deadlines[name] > 0; }

    function remaining(name) {
        const seconds = Math.max(0, Math.ceil((deadlines[name] - now) / 1000));
        return Math.floor(seconds / 60) + ":" + String(seconds % 60).padStart(2, "0");
    }

    function schedule(name, minutes) {
        if (!name || !Number.isInteger(minutes) || minutes < 1 || minutes > 1440) return;
        Theme.state.noteReminders = Object.assign({}, deadlines, { [name]: Date.now() + minutes * 60000 });
    }

    function cancel(name) {
        if (!pending(name)) return;
        const next = Object.assign({}, deadlines);
        delete next[name];
        Theme.state.noteReminders = next;
    }

    function nextInterval(current) {
        if (root.active) return 1000;
        let soonest = Infinity;
        for (const name of Object.keys(root.deadlines)) {
            const ms = root.deadlines[name] - current;
            if (ms < soonest) soonest = ms;
        }
        return Math.max(1000, Math.min(30000, Math.ceil(soonest)));
    }

    function tick() {
        if (!enabled) {
            poll.stop();
            return;
        }
        if (_ticking) return;
        _ticking = true;
        try {
            if (!anyDeadlines) {
                poll.stop();
                return;
            }
            if (!directory) {
                ensureDirectory();
                return;
            }
            const current = Date.now();
            if (root.active) root.now = current;
            const due = Object.keys(root.deadlines).filter(name => root.deadlines[name] <= current);
            if (due.length) {
                const next = Object.assign({}, root.deadlines);
                for (const name of due) delete next[name];
                Theme.state.noteReminders = next;
                Quickshell.execDetached(["python3", Quickshell.shellPath("note/notes.py"), "remind", root.directory, ...due]);
                if (!Object.keys(next).length) {
                    poll.stop();
                    return;
                }
            }
            poll.interval = nextInterval(current);
            poll.restart();
        } finally {
            _ticking = false;
        }
    }

    Component.onCompleted: if (enabled && anyDeadlines) ensureDirectory()
    onEnabledChanged: if (!enabled) poll.stop(); else if (anyDeadlines) tick()
    onDeadlinesChanged: {
        if (!enabled) return;
        if (active) now = Date.now();
        tick();
    }
    onDirectoryChanged: if (enabled) tick()
    onActiveChanged: {
        if (!enabled) return;
        if (active) now = Date.now();
        if (hasDeadlines) tick();
    }

    Timer {
        id: poll
        interval: 1000
        repeat: false
        onTriggered: root.tick()
    }
}
