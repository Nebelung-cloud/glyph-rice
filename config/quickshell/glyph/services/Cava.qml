pragma Singleton

import Quickshell
import Quickshell.Io
import QtQuick

// cava в фоне, пока кто-то смотрит (active): 8 полос моно 0…1, от баса к верхам (число — в cava.conf)
Singleton {
    id: root

    property bool active: false
    property var bars: [0, 0, 0, 0, 0, 0, 0, 0]
    property string _last: ""

    Process {
        running: root.active
        command: ["cava", "-p", Quickshell.shellPath("services/cava.conf")]
        stdout: SplitParser {
            onRead: line => {
                if (line === root._last) return;
                root._last = line;
                const parts = line.split(";");
                const out = [];
                for (let i = 0; i < parts.length; i++) {
                    if (parts[i] !== "") out.push(+parts[i] * 0.01);
                }
                if (out.length) root.bars = out;
            }
        }
        onRunningChanged: if (!running) { root._last = ""; root.bars = [0, 0, 0, 0, 0, 0, 0, 0]; }
    }
}
