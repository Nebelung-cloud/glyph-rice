pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Notifications

// уведомления: новое — остров сверху и вспышка Glyph, история — карточками в быстрых настройках
Singleton {
    id: root

    readonly property var list: server.trackedNotifications.values
    property var times: ({}) // id → когда пришло: у Notification своего времени нет
    property var sources: ({}) // в том числе отправители без .desktop, даже если история очищена
    signal arrived(var n)

    readonly property int maxTracked: 50
    // прогресс долгих задач — hint value (notify-send -h int:value:64 …): нижняя полоса Glyph
    readonly property var task: {
        for (let i = list.length - 1; i >= 0; i--) {
            const n = list[i];
            if (n.hints?.value !== undefined && mode(source(n).key) === "all") return n;
        }
        return null;
    }

    function desktopApp(entry) {
        return { key: "desktop:" + entry.id, name: entry.name || entry.id, icon: entry.icon };
    }
    function source(n) {
        const id = n.desktopEntry.trim().replace(/\.desktop$/i, "");
        const name = n.appName.trim();
        if (id) {
            const entry = DesktopEntries.byId(id) ?? DesktopEntries.heuristicLookup(id);
            return entry ? desktopApp(entry) : { key: "desktop:" + id, name: name || id };
        }
        if (name) {
            const entry = DesktopEntries.heuristicLookup(name);
            if (entry) return desktopApp(entry);
            const matches = DesktopEntries.applications.values.filter(e => e.name.toLowerCase() === name.toLowerCase());
            if (matches.length === 1) return desktopApp(matches[0]);
        }
        return { key: "name:" + name.toLowerCase(), name: name || "Unknown app" };
    }
    function remember(app) {
        if (!sources[app.key]) sources = Object.assign({}, sources, { [app.key]: app });
    }
    function rememberMuted() {
        let next = null;
        for (const [key, rule] of Object.entries(Theme.state.mutedNoteApps)) {
            if (!sources[key]) {
                if (!next) next = Object.assign({}, sources);
                next[key] = { key, name: typeof rule === "string" ? rule : rule.name };
            }
        }
        if (next) sources = next;
    }
    function mode(key) {
        const rule = Theme.state.mutedNoteApps[key];
        return typeof rule === "string" ? "off" : rule?.mode ?? "all";
    }
    function setMode(app, mode) {
        remember(app);
        const apps = Object.assign({}, Theme.state.mutedNoteApps);
        if (mode === "all") delete apps[app.key];
        else apps[app.key] = { name: app.name, mode };
        Theme.state.mutedNoteApps = apps;
    }

    Component.onCompleted: {
        rememberMuted();
        if (Theme.state.unread !== list.length) Theme.state.unread = list.length;
    }
    Connections {
        target: Theme.state
        function onMutedNoteAppsChanged() {
            root.rememberMuted();
            // Quickshell обновляет tracked-уведомление по ID в обход onNotification.
            for (const n of root.list.slice()) {
                if (root.mode(root.source(n).key) === "off") n.dismiss();
            }
        }
    }

    NotificationServer {
        id: server
        actionsSupported: true
        imageSupported: false // n.image нигде не рисуется (везде appIcon); отключаем передачу сырых RGBA-битмапов по D-Bus
        keepOnReload: false
        onNotification: n => {
            const app = root.source(n);
            root.remember(app);
            const mode = root.mode(app.key);
            if (mode === "off") return;
            n.tracked = true;
            root.times = Object.assign({}, root.times, { [n.id]: Date.now() });
            // ограничиваем историю, чтобы за долгий аптайм уведомления не копились бесконечно
            if (root.list.length > root.maxTracked) {
                let over = root.list.length - root.maxTracked;
                for (const old of root.list.slice()) {
                    if (over <= 0) break;
                    if (old.id !== n.id && old.urgency !== NotificationUrgency.Critical) {
                        old.dismiss();
                        over--;
                    }
                }
            }
            if (mode === "all" && (!Theme.state.dnd || n.urgency === NotificationUrgency.Critical)) root.arrived(n);
        }
    }

    function clear() { for (const n of list.slice()) n.dismiss(); }
    function ago(n, now) {
        const m = Math.floor((now - (times[n.id] ?? now)) / 60000);
        return m < 1 ? "now" : m < 60 ? `${m} min` : `${Math.floor(m / 60)} h`;
    }

    // счёт — в состояние: лок пишет «3 notifications»; заодно чистим times от ушедших уведомлений
    onListChanged: {
        if (Theme.state.unread !== list.length) Theme.state.unread = list.length;
        if (!list.length) {
            if (Object.keys(times).length) times = {};
            return;
        }
        const live = new Set(list.map(n => String(n.id)));
        const keys = Object.keys(times);
        if (keys.length > live.size + 10) {
            const pruned = {};
            for (const k of keys) if (live.has(k)) pruned[k] = times[k];
            times = pruned;
        }
    }
}
