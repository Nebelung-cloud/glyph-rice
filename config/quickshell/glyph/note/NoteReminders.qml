import QtQuick
import Quickshell
import qs

Scope {
    id: root

    required property string directory
    property bool active: false
    readonly property var deadlines: Theme.state.noteReminders
    readonly property bool hasDeadlines: root.directory !== "" && Object.keys(root.deadlines).length > 0
    property double now: Date.now()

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
        if (!hasDeadlines) {
            poll.stop();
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
    }

    onDeadlinesChanged: {
        if (active) now = Date.now();
        tick();
    }
    onDirectoryChanged: tick()
    onActiveChanged: {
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
