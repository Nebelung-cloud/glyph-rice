import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Pam
import Quickshell.Wayland
import "lock"

// блокировка — отдельный процесс, как в demonshot: qs -p …/glyph/lock.qml (его зовёт `rice lock`). Разблокировались — выходим.
// Упал шелл — лок живёт; упал лок — Hyprland держит экран закрытым, SUPER+ALT+L поднимает его заново
ShellRoot {
    id: shell
    // hot-reload пересоздаёт WlSessionLock: старый умирает, процесс висит без экрана
    settings.watchFiles: false

    QtObject {
        id: gate
        property string buffer: ""
        property bool fail: false
        property bool leaving: false // пароль принят: поверхность доигрывает уход, потом unlockT снимает лок
        property string note: ""     // что PAM сказал, кроме вопроса: faillock — «account is locked… minutes left», иначе пусто
        readonly property bool busy: pam.active
        function submit() {
            if (!buffer || pam.active || leaving) return;
            note = "";
            pam.start();
        }
    }

    PamContext {
        id: pam
        config: "lock"
        configDirectory: Quickshell.shellPath("pam")
        onResponseRequiredChanged: if (responseRequired) respond(gate.buffer)
        onPamMessage: if (!responseRequired) gate.note = (gate.note + " " + message).trim()
        onCompleted: res => {
            gate.buffer = "";
            if (res === PamResult.Success) {
                gate.leaving = true;
                unlockT.start();
            } else gate.fail = true;
        }
    }
    Timer { id: unlockT; interval: 470; onTriggered: lock.locked = false }

    property string layout: "en"
    property string mainKbdName: ""
    function abbr(name) { return name.slice(0, 2).toLowerCase(); }
    Process {
        id: kbdProc
        running: true
        command: ["hyprctl", "devices", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                let keys;
                try { keys = JSON.parse(text).keyboards; } catch (e) { return; }
                const main = keys?.find(k => k.main) ?? keys?.[0];
                if (!main) return;
                shell.mainKbdName = main.name ?? "";
                if (main.active_keymap) shell.layout = shell.abbr(main.active_keymap);
            }
        }
    }
    Timer { id: kbdRefresh; interval: 100; onTriggered: if (!kbdProc.running) kbdProc.running = true }
    Connections {
        target: Hyprland
        function onRawEvent(e) {
            if (e.name !== "activelayout") return;
            const comma = e.data.indexOf(",");
            const dev = comma >= 0 ? e.data.slice(0, comma) : "";
            if (!shell.mainKbdName || dev === shell.mainKbdName) {
                kbdRefresh.stop();
                shell.layout = shell.abbr(e.data.slice(comma + 1));
            } else if (dev) {
                kbdRefresh.restart();
            }
        }
    }

    WlSessionLock {
        id: lock
        locked: true
        // ponytail: lockedChanged после locked = false не приходит (quickshell 0.3.2), а secure падает — выходим по нему
        onSecureChanged: if (!secure) Qt.quit()

        LockSurface { auth: gate; layout: shell.layout }
    }
}
