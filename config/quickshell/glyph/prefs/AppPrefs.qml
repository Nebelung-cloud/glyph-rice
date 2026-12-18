import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs
import qs.components

Column {
    id: root

    property bool active: false
    property bool system: false
    property bool systemLoaded: false
    property Item selected: null
    property var systemApps: ({})
    property string systemError: ""
    property string shortcutError: ""
    readonly property string error: system ? systemError : shortcutError
    readonly property string followSystem: "/system"
    readonly property var entries: active ? DesktopEntries.applications.values : []
    readonly property var shortcutApps: entries.filter(e => !e.noDisplay && e.id && !/[\r\n]/.test(e.id))
        .map(e => ({
            id: e.id, name: e.name, genericName: e.genericName, icon: e.icon,
            hay: [e.name, e.genericName, e.id].filter(Boolean).join(" ").toLowerCase()
        }))
        .sort((a, b) => a.name.localeCompare(b.name) || a.id.localeCompare(b.id))
    readonly property var roleList: [
        { id: "browser", name: "Web browser", formats: "Web links · HTML", aliases: "браузер" },
        { id: "files", name: "File manager", formats: "Folders", aliases: "файлы папки" },
        { id: "editor", name: "Text editor", formats: "Plain text files", aliases: "редактор" },
        { id: "terminal", name: "Terminal", aliases: "терминал" },
        { id: "audio", name: "Audio mixer", aliases: "микшер" },
        { id: "sysmon", name: "System monitor", aliases: "системный монитор" },
        { id: "music", name: "Music", aliases: "музыка" },
        { id: "communication", name: "Messaging", aliases: "мессенджер" },
        { id: "todo", name: "To-do", aliases: "задачи" },
        { id: "mail", name: "Mail", formats: "Email links", aliases: "почта", systemOnly: true },
        { id: "pdf", name: "PDF", formats: "PDF documents", aliases: "документы", systemOnly: true },
        { id: "images", name: "Images", formats: "JPEG · PNG · GIF · WebP", aliases: "картинки изображения", systemOnly: true },
        { id: "video", name: "Video", formats: "MP4 · Matroska · WebM", aliases: "видео", systemOnly: true },
        { id: "mediaAudio", name: "Audio files", formats: "MP3 · FLAC · WAV", aliases: "аудиофайлы", systemOnly: true }
    ]
    readonly property var visibleIndices: roleList.map((role, i) => (system ? role.formats : !role.systemOnly) ? i : -1)
        .filter(i => i >= 0)
    readonly property var currentSystem: selected?.systemInfo ?? null
    readonly property var searchItems: [
        ["Applies to", scope, "default apps shortcuts system defaults приложения по умолчанию"],
        ...roleList.map((role, index) => [role.name, () => focusRole(index), (role.formats ?? "") + " " + role.aliases])
    ]

    spacing: 16
    onActiveChanged: {
        if (active) systemRequest(["read"]);
        else systemLoaded = false;
    }

    function selectRole(row) {
        selected = row;
        search.clear();
        apps.currentIndex = 0;
        apps.positionViewAtBeginning();
    }

    function focusRole(index) {
        if (!visibleIndices.includes(index)) setScope(!!roleList[index].systemOnly);
        const row = roles.itemAt(index);
        if (!row?.visible) return;
        selectRole(row);
        row.forceActiveFocus();
    }

    function setScope(value) {
        if (system === value) return;
        system = value;
        if (!visibleIndices.includes(selected?.index)) selectRole(roles.itemAt(0));
        else search.clear();
        if (system && !systemLoaded) systemRequest(["read"]);
    }

    function systemRequest(args) {
        if (systemIO.running) return;
        systemIO.command = ["python3", Quickshell.shellPath("prefs/system-apps.py"), ...args];
        systemIO.running = true;
    }

    function save(id) {
        if (system && systemIO.running) return;
        if (system) systemRequest(["set", selected.modelData.id, id]);
        else {
            shortcutError = "";
            selected.save(id);
        }
    }

    Process {
        id: systemIO
        stdout: StdioCollector { id: response }
        onExited: code => {
            try {
                if (code !== 0) throw Error("Could not run the system app helper");
                const result = JSON.parse(response.text);
                root.systemApps = result.roles;
                root.systemError = result.error;
                root.systemLoaded = true;
            } catch (error) {
                root.systemError = "Couldn't read or save system defaults.";
            }
        }
    }

    Pick {
        id: scope
        label: "applies to"
        opts: ["Shortcuts", "System"]
        seg: 128
        cur: root.system ? 1 : 0
        onPicked: i => {
            root.setScope(i === 1);
            scope.forceActiveFocus();
        }
    }

    Row {
        spacing: 24

        Column {
            id: roleColumn
            readonly property int rowHeight: 51
            readonly property int maxRows: Math.max(root.roleList.filter(role => !role.systemOnly).length,
                root.roleList.filter(role => role.formats).length)
            width: 386
            spacing: 5
            height: maxRows * rowHeight + (maxRows - 1) * spacing
            Repeater {
                id: roles
                onItemAdded: (index, item) => {
                    if (index === 0 && !root.selected) root.selected = item;
                }
                model: root.roleList
                delegate: Choice {
                    id: roleRow
                    required property var modelData
                    required property int index
                    readonly property string appId: root.active && !modelData.systemOnly ? file.text().split("\n", 1)[0] : ""
                    readonly property var app: appId ? root.entries.find(e => e.id === appId) : null
                    readonly property var systemInfo: root.systemApps[modelData.id]
                    readonly property string systemName: systemInfo?.primary?.name || "No system default"
                    width: parent.width
                    height: roleColumn.rowHeight
                    visible: root.system ? !!modelData.formats : !modelData.systemOnly
                    chosen: root.selected === roleRow
                    title: modelData.name
                    detail: {
                        if (root.system) {
                            if (!systemInfo) return root.systemError ? "Unavailable" : "Reading defaults…";
                            return systemInfo.mixed ? "Mixed defaults" : systemName;
                        }
                        if (appId === root.followSystem) return systemInfo ? `System · ${systemName}` : "System default";
                        return app ? app.name : appId ? `Missing · ${appId}` : "From Hyprland config";
                    }
                    activeFocusOnTab: true

                    function save(id) { file.setText(id ? id + "\n" : ""); }

                    FileView {
                        id: file
                        path: root.active && !roleRow.modelData.systemOnly ? Theme.riceState + "/glyph-apps/" + roleRow.modelData.id : ""
                        printErrors: false
                        watchChanges: root.active && !roleRow.modelData.systemOnly
                        atomicWrites: true
                        onFileChanged: reload()
                        onLoadFailed: err => {
                            if (err !== FileViewError.FileNotFound) root.shortcutError = "Couldn't read the shortcut settings.";
                        }
                        onSaveFailed: {
                            root.shortcutError = "Couldn't save the shortcut app.";
                            reload();
                        }
                    }

                    onPicked: {
                        root.selectRole(roleRow);
                        forceActiveFocus();
                    }
                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
                            const i = root.visibleIndices.indexOf(index);
                            const next = root.visibleIndices[i + (event.key === Qt.Key_Up ? -1 : 1)];
                            if (next !== undefined) {
                                const row = roles.itemAt(next);
                                root.selectRole(row);
                                row.forceActiveFocus();
                            }
                        } else if (event.key === Qt.Key_Right || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            search.forceActiveFocus();
                        } else return;
                        event.accepted = true;
                    }
                }
            }
        }

        Column {
            width: 520
            spacing: 8

            Rectangle {
                width: parent.width
                height: 50
                radius: Theme.corner(25)
                color: Theme.s2
                border { width: search.activeFocus ? 1 : 0; color: Theme.fg }
                Icon { x: 18; anchors.verticalCenter: parent.verticalCenter; text: "\u{F0349}"; color: Theme.grey }
                TextInput {
                    id: search
                    anchors { left: parent.left; leftMargin: 50; right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
                    activeFocusOnTab: true
                    clip: true
                    font { family: Theme.ui; pixelSize: 19 }
                    color: Theme.fg
                    selectionColor: Theme.mute
                    Accessible.name: "Search apps"
                    Text { visible: !search.text; text: "Search apps"; font: search.font; color: Theme.grey }
                    Keys.onUpPressed: event => event.accepted = true
                    Keys.onDownPressed: event => {
                        if (apps.count) apps.forceActiveFocus();
                        event.accepted = true;
                    }
                }
            }

            ListView {
                id: apps
                width: parent.width
                height: 404
                clip: true
                spacing: 5
                boundsBehavior: Flickable.StopAtBounds
                activeFocusOnTab: true
                keyNavigationEnabled: false
                model: {
                    const query = search.text.trim().toLowerCase();
                    if (!root.system) {
                        const matches = query
                            ? root.shortcutApps.filter(app => app.hay.includes(query))
                            : root.shortcutApps.slice();
                        if (query) return matches;
                        if (root.selected?.modelData.formats && !root.systemError) matches.unshift({
                            id: root.followSystem, name: "Follow system default",
                            icon: "emblem-symbolic-link", detail: root.selected.systemInfo ? root.selected.systemName : ""
                        });
                        matches.unshift({ id: "", name: "Use Hyprland config", icon: "view-refresh" });
                        return matches;
                    }
                    const choices = root.currentSystem?.choices ?? [];
                    const first = root.currentSystem?.primary?.id;
                    return choices.filter(app => !query || [app.name, app.genericName, app.id]
                        .some(text => text && text.toLowerCase().includes(query)))
                        .sort((a, b) => Number(b.id === first) - Number(a.id === first)
                            || a.name.localeCompare(b.name) || a.id.localeCompare(b.id));
                }
                onModelChanged: {
                    currentIndex = 0;
                    positionViewAtBeginning();
                }
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Left) root.selected?.forceActiveFocus();
                    else if (event.key === Qt.Key_Up) {
                        if (currentIndex <= 0) search.forceActiveFocus();
                        else decrementCurrentIndex();
                    } else if (event.key === Qt.Key_Down) {
                        incrementCurrentIndex();
                    } else if (currentItem && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space))
                        root.save(currentItem.modelData.id);
                    else return;
                    event.accepted = true;
                }
                ScrollBar.vertical: ScrollBar {}
                Lb {
                    anchors.centerIn: parent
                    visible: apps.count === 0 && !root.error
                    text: root.system && !root.currentSystem && systemIO.running ? "reading defaults…"
                        : search.text ? "no matching apps" : "no compatible apps"
                }

                delegate: Choice {
                    required property var modelData
                    required property int index
                    width: apps.width - 12
                    height: modelData.detail ? 51 : 46
                    title: modelData.name
                    detail: modelData.detail ?? ""
                    appIcon: modelData.icon || "application-x-executable"
                    chosen: modelData.id === (root.system
                        ? root.currentSystem?.mixed ? null : root.currentSystem?.primary?.id
                        : root.selected?.appId)
                    highlighted: ListView.isCurrentItem && apps.activeFocus
                    onPicked: {
                        apps.currentIndex = index;
                        apps.forceActiveFocus();
                        root.save(modelData.id);
                    }
                }
            }

            Lb {
                text: root.error || (root.system ? root.selected?.modelData.formats ?? "" : "")
                color: root.error ? Theme.accent : Theme.grey
            }
        }
    }

    component Choice: Rectangle {
        id: choice
        property string title
        property string detail
        property string appIcon
        property bool chosen: false
        property bool highlighted: false
        signal picked
        radius: Theme.corner(13)
        color: chosen || hover.hovered || highlighted ? Theme.s2 : Theme.s1
        border { width: choice.activeFocus || highlighted ? 1 : 0; color: Theme.fg }
        Accessible.role: Accessible.Button
        Accessible.name: detail ? title + ", " + detail : title
        Accessible.onPressAction: picked()

        Image {
            id: icon
            x: 14
            anchors.verticalCenter: parent.verticalCenter
            width: visible ? 24 : 0
            height: 24
            sourceSize: Qt.size(24, 24)
            asynchronous: true
            visible: !!choice.appIcon
            source: visible ? Quickshell.iconPath(choice.appIcon, "application-x-executable") : ""
        }
        Column {
            anchors {
                left: icon.right
                leftMargin: icon.visible ? 13 : 0
                right: dot.left
                rightMargin: 12
                verticalCenter: parent.verticalCenter
            }
            Text {
                width: parent.width
                text: choice.title
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.fg
                font { family: Theme.ui; pixelSize: 18 }
            }
            Text {
                width: parent.width
                visible: !!text
                text: choice.detail
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.grey
                font { family: Theme.ui; pixelSize: 14 }
            }
        }
        Rectangle {
            id: dot
            anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
            width: 7
            height: width
            radius: width / 2
            color: Theme.accent
            visible: choice.chosen
        }
        HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: choice.picked() }
    }
}
