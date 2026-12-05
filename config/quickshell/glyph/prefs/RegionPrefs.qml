pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs
import qs.components
import qs.services

Row {
    id: root

    required property bool active
    readonly property bool authorizing: applySystem.running
    signal systemChangeFinished
    readonly property var searchItems: [
        ["System locale", () => root.open(localeRow), "language region язык локаль регион"],
        ["Time zone", () => root.open(zoneRow), "system time timezone время часовой пояс"],
        ["Clock format", () => { root.editor = null; format.forceActiveFocus(); }, "clock 12 24 am pm формат часы время"],
        ["Weather location", () => root.open(weatherRow), "city forecast город погода прогноз"],
        ["Keyboard layouts", () => root.open(keyboardRow), "xkb language раскладки клавиатура язык"]
    ]

    property string localeName: ""
    property string timezone: ""
    property string sync: ""
    property string systemMessage: ""
    property bool timedateAvailable: true
    property Item editor: null
    property var options: []
    property string choiceMessage: ""
    readonly property bool busy: catalog.running || places.running
    readonly property var matches: {
        if (editor === weatherRow) return options;
        const query = input.text.trim().toLowerCase().replace(/_/g, " ");
        return options.filter(option => option.label.toLowerCase().replace(/_/g, " ").includes(query));
    }
    readonly property string placeName: Weather.manualLoc ? (Weather.place?.label || Weather.manualLoc) : Weather.envLoc
        ? `Environment · ${Weather.envLoc}` : Weather.detectedLoc ? `By IP · ${Weather.detectedLoc}` : "By IP"

    spacing: 44
    Keys.onEscapePressed: event => {
        event.accepted = root.editor !== null;
        if (event.accepted) root.dismiss();
    }

    onActiveChanged: {
        if (active) {
            timedateAvailable = true;
            refreshSystem();
            Sys.refreshKeyboard();
        } else {
            catalog.running = false;
            places.running = false;
            editor = null;
        }
    }

    function refreshSystem() {
        localeStatus.running = true;
        timeStatus.running = true;
    }

    function toggle(row) {
        if (editor === row) dismiss();
        else open(row);
    }

    function open(row) {
        if (busy || authorizing) return;
        editor = row;
        options = [];
        input.clear();
        choiceMessage = "";
        if (row.catalog.length) catalog.exec(row.catalog);
        input.forceActiveFocus();
    }

    function dismiss() {
        catalog.running = false;
        places.running = false;
        const row = editor;
        editor = null;
        row?.forceActiveFocus();
    }

    function searchPlaces() {
        const query = input.text.trim();
        if (busy || query.length < 2) return;
        options = [];
        choiceMessage = "";
        const language = /[\u0400-\u04ff]/.test(query) ? "ru" : Qt.locale().name.split("_")[0];
        places.exec(["curl", "-fsS", "--max-time", "12",
            `https://geocoding-api.open-meteo.com/v1/search?count=10&language=${encodeURIComponent(language)}&name=${encodeURIComponent(query)}`]);
    }

    function apply(option) {
        if (!option || busy || authorizing) return;
        if (editor === weatherRow) {
            Theme.state.weatherPlace = option;
            dismiss();
        } else if (editor === zoneRow || editor === localeRow) {
            systemMessage = "";
            const command = editor === zoneRow ? ["timedatectl", "set-timezone", option.label]
                : ["localectl", "set-locale", "LANG=" + option.label];
            if (option.label === (editor === zoneRow ? timezone : localeName)) {
                dismiss();
                return;
            }
            applySystem.localeChange = editor === localeRow;
            applySystem.failed = false;
            applySystem.errorLine = "";
            dismiss();
            applySystem.exec(command);
        }
    }

    SystemClock { id: clock; enabled: root.active; precision: SystemClock.Seconds }
    Timer { interval: 15000; running: root.active && root.timedateAvailable; repeat: true; onTriggered: timeStatus.running = true }

    Process {
        id: localeStatus
        environment: ({ LC_ALL: "C", SYSTEMD_COLORS: "0" })
        command: ["localectl", "--no-pager", "status"]
        stdout: StdioCollector {
            onStreamFinished: root.localeName = text.match(/\bLANG=([^\s]+)/)?.[1] ?? ""
        }
    }
    Process {
        id: timeStatus
        command: ["timedatectl", "show", "-p", "Timezone", "-p", "NTP", "-p", "NTPSynchronized"]
        onExited: code => { if (code !== 0) root.timedateAvailable = false; }
        stdout: StdioCollector {
            onStreamFinished: {
                const zone = text.match(/^Timezone=(.+)$/m)?.[1] ?? "";
                if (zone && root.timezone !== zone) Date.timeZoneUpdated();
                root.timezone = zone;
                root.sync = /^NTPSynchronized=yes$/m.test(text) ? "Clock synchronized"
                    : /^NTP=yes$/m.test(text) ? "Waiting for time sync"
                    : /^NTP=no$/m.test(text) ? "Automatic time off" : "";
            }
        }
    }
    Process {
        id: catalog
        environment: ({ LC_ALL: "C", SYSTEMD_COLORS: "0" })
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.editor === null || root.editor === weatherRow) return;
                root.options = text.trim().split(/\r?\n/).filter(Boolean).map(label => ({ label }));
            }
        }
        onExited: code => { if (code !== 0 && root.editor !== null) root.choiceMessage = "Could not read the system list"; }
    }
    Process {
        id: places
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.editor !== weatherRow || !text.trim()) return;
                try {
                    const results = JSON.parse(text).results ?? [];
                    root.options = results.filter(p => Weather.coordinates(p.latitude, p.longitude)).map(p => ({
                        label: [...new Set([p.name, p.admin1, p.country].filter(Boolean))].join(", "),
                        lat: p.latitude,
                        lon: p.longitude
                    }));
                } catch (e) {
                    root.choiceMessage = "Could not read city results";
                }
                if (!root.options.length && !root.choiceMessage) root.choiceMessage = "No cities found";
            }
        }
        onExited: code => { if (code !== 0 && root.editor === weatherRow) root.choiceMessage = "City search unavailable"; }
    }
    Process {
        id: applySystem
        property bool localeChange: false
        property bool failed: false
        property string errorLine: ""
        stderr: StdioCollector {
            id: applyStderr
            onStreamFinished: {
                const line = text.trim().split("\n")[0] ?? "";
                applySystem.errorLine = line;
                if (applySystem.failed && line) root.systemMessage = line;
            }
        }
        onExited: code => {
            failed = code !== 0;
            root.systemMessage = failed ? (errorLine || "System change failed")
                : localeChange ? "Sign out and back in to use the new locale" : "Time zone updated";
            root.refreshSystem();
            root.systemChangeFinished();
        }
    }

    component ChoiceButton: Rectangle {
        id: action
        required property string text
        signal hit

        width: label.implicitWidth + 36
        height: 48
        radius: Theme.corner(24)
        color: Theme.s2
        opacity: enabled ? 1 : 0.5
        border { width: 1; color: activeFocus || hover.hovered ? Theme.fg : Theme.s3 }
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: text
        Lb { id: label; anchors.centerIn: parent; text: action.text; color: Theme.fg }
        TapHandler { onTapped: action.hit() }
        HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
        Keys.onPressed: e => {
            if (e.key !== Qt.Key_Return && e.key !== Qt.Key_Enter && e.key !== Qt.Key_Space) return;
            action.hit();
            e.accepted = true;
        }
    }

    Item {
        width: 540
        height: 516

        Column {
            width: parent.width
            visible: root.editor === null
            spacing: 18

            Lb { text: "system time" }
            Row {
                spacing: 16
                Num { id: time; text: Theme.hh(clock.date) + ":" + Qt.formatTime(clock.date, "mm"); font.pixelSize: 132 }
                Lb {
                    anchors.baseline: time.baseline
                    text: Theme.state.clock24 ? Qt.formatTime(clock.date, "ss") : clock.date.getHours() < 12 ? "am" : "pm"
                    px: 19
                }
            }
            Lb { text: Qt.formatDate(clock.date, "dddd · d MMMM yyyy"); px: 15; color: Theme.fg }
            Lb { visible: !!root.sync; text: root.sync }
            Pick {
                id: format
                label: "clock"
                opts: ["12 h", "24 h"]
                cur: Theme.state.clock24 ? 1 : 0
                onPicked: i => Theme.state.clock24 = i === 1
            }

            Rectangle { width: parent.width; height: 1; color: Theme.s3 }
            Setting {
                id: keyboardRow
                width: parent.width
                title: "Keyboard layouts"
                detail: [Sys.kbd, Sys.keyboardLayouts.join(" · ")].filter(Boolean).join("  /  ") || "No keyboard detected"
                catalog: ["localectl", "list-x11-keymap-layouts"]
            }
        }

        Rectangle {
            anchors.fill: parent
            visible: root.editor !== null
            radius: Theme.corner(26)
            color: Theme.s1
            border { width: 1; color: Theme.s3 }

            Column {
                anchors { fill: parent; margins: 22 }
                spacing: 12

                Item {
                    width: parent.width
                    height: heading.implicitHeight
                    Lb { id: heading; text: root.editor === keyboardRow ? "Available XKB layouts" : root.editor?.title ?? ""; px: 15; color: Theme.fg }
                    Lb {
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        text: "esc back"
                        TapHandler { onTapped: root.dismiss() }
                        HoverHandler { cursorShape: Qt.PointingHandCursor }
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 52
                    radius: Theme.corner(14)
                    color: Theme.s2
                    border { width: input.activeFocus ? 1 : 0; color: Theme.fg }
                    TextInput {
                        id: input
                        anchors { left: parent.left; right: parent.right; margins: 14; verticalCenter: parent.verticalCenter }
                        font { family: Theme.ui; pixelSize: 23 }
                        color: Theme.fg
                        selectionColor: Theme.mute
                        activeFocusOnTab: true
                        clip: true
                        Accessible.name: root.editor === weatherRow ? "Search for a city" : "Filter choices"
                        onTextEdited: {
                            if (root.editor !== weatherRow) return;
                            root.options = [];
                            root.choiceMessage = "";
                        }
                        readOnly: root.editor === weatherRow && places.running
                        Keys.onPressed: e => {
                            if (e.key === Qt.Key_Up) choices.decrementCurrentIndex();
                            else if (e.key === Qt.Key_Down) choices.incrementCurrentIndex();
                            else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                                if (root.editor === weatherRow && !choices.count) root.searchPlaces();
                                else root.apply(root.matches[choices.currentIndex]);
                            } else return;
                            e.accepted = true;
                        }
                        Text {
                            visible: !input.displayText
                            text: root.editor === weatherRow ? "City or postal code" : "Filter list"
                            font: input.font
                            color: Theme.grey
                        }
                    }
                }

                ListView {
                    id: choices
                    width: parent.width
                    height: 278
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    keyNavigationEnabled: false
                    model: root.matches
                    onModelChanged: {
                        currentIndex = count ? 0 : -1;
                        positionViewAtBeginning();
                    }

                    Lb {
                        anchors.centerIn: parent
                        visible: !choices.count
                        text: root.busy ? "Loading…" : root.choiceMessage || (root.editor === weatherRow
                            ? "Enter a city to search" : "No matching entries")
                    }

                    delegate: Rectangle {
                        id: option
                        required property var modelData
                        required property int index
                        width: ListView.view.width
                        height: 46
                        radius: Theme.corner(12)
                        color: ListView.isCurrentItem || optionHover.hovered ? Theme.s2 : "transparent"
                        Lb {
                            anchors { left: parent.left; right: parent.right; margins: 14; verticalCenter: parent.verticalCenter }
                            text: option.modelData.label
                            elide: Text.ElideRight
                            color: Theme.fg
                            px: 14
                        }
                        HoverHandler { id: optionHover; cursorShape: Qt.PointingHandCursor }
                        TapHandler {
                            onTapped: {
                                choices.currentIndex = option.index;
                                input.forceActiveFocus();
                            }
                        }
                    }
                }

                Row {
                    spacing: 10
                    ChoiceButton {
                        visible: root.editor === weatherRow && !choices.count
                        enabled: !root.busy && input.text.trim().length >= 2
                        text: "Search"
                        onHit: root.searchPlaces()
                    }
                    ChoiceButton {
                        visible: root.editor !== keyboardRow && choices.count > 0
                        text: "Apply"
                        onHit: root.apply(root.matches[choices.currentIndex])
                    }
                    ChoiceButton {
                        visible: root.editor === weatherRow
                        text: "Use automatic location"
                        onHit: {
                            Theme.state.weatherPlace = null;
                            root.dismiss();
                        }
                    }
                }
            }
        }
    }

    Column {
        width: 456
        spacing: 16
        Setting {
            id: localeRow
            width: parent.width
            title: "System locale"
            detail: root.localeName || "System default"
            catalog: ["localectl", "list-locales"]
        }
        Setting {
            id: zoneRow
            width: parent.width
            title: "Time zone"
            detail: root.timezone || "Unavailable"
            catalog: ["timedatectl", "list-timezones"]
        }
        Setting {
            id: weatherRow
            width: parent.width
            title: "Weather location"
            detail: root.placeName
        }
        Row {
            spacing: 12
            visible: Weather.ok
            Icon { anchors.verticalCenter: parent.verticalCenter; text: Weather.glyph(Weather.now?.code ?? 0, Weather.now?.day); font.pixelSize: 24 }
            Lb {
                anchors.verticalCenter: parent.verticalCenter
                text: Weather.ok ? `${Math.round(Weather.now.temp)} °C · ${Weather.name(Weather.now.code)}` : ""
                px: 14
            }
        }
        Lb {
            width: parent.width
            visible: !!text
            text: root.systemMessage
            wrapMode: Text.Wrap
        }
    }

    component Setting: Rectangle {
        id: setting

        required property string title
        required property string detail
        property var catalog: []

        height: 86
        radius: Theme.corner(20)
        color: root.editor === setting || hover.hovered ? Theme.s2 : Theme.s1
        border { width: 1; color: setting.activeFocus ? Theme.fg : Theme.s3 }
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: title
        Accessible.description: detail

        Column {
            anchors { left: parent.left; right: arrow.left; margins: 20; verticalCenter: parent.verticalCenter }
            spacing: 6
            Lb { text: setting.title }
            Text {
                width: parent.width
                text: setting.detail
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.fg
                font { family: Theme.ui; pixelSize: 23 }
            }
        }
        Lb {
            id: arrow
            anchors { right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter }
            text: "→"
            px: 20
        }
        HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: root.toggle(setting) }
        Keys.onPressed: e => {
            if (e.key !== Qt.Key_Return && e.key !== Qt.Key_Enter && e.key !== Qt.Key_Space && e.key !== Qt.Key_Right) return;
            root.toggle(setting);
            e.accepted = true;
        }
    }
}
