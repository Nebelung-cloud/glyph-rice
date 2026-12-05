pragma ComponentBehavior: Bound

import QtQuick
import qs
import qs.components

Stage {
    id: root

    required property var sections
    required property var pages
    signal picked(var entry)
    signal dismissed

    visible: false

    readonly property var groups: sections.map((title, index) => ({
        title, index, detail: "Section", aliases: pages.find(page => page.k === index)?.searchAliases ?? ""
    }))
    readonly property var entries: {
        if (!visible) return [];
        const items = groups.slice();
        for (const page of pages) {
            for (const item of page.searchItems.filter(Boolean)) {
                const [title, target, aliases] = item;
                items.push({ title, target, aliases, index: page.k, detail: sections[page.k] });
            }
        }
        return items;
    }
    readonly property var matches: {
        if (!visible) return [];
        const query = input.text.trim().toLowerCase().replace(/\s+/g, " ");
        if (!query) return groups;
        const words = query.split(" ");
        const ranked = [];
        for (const entry of entries) {
            const name = entry.title.toLowerCase();
            const aliases = (entry.aliases ?? "").toLowerCase();
            const haystack = `${name} ${aliases} ${sections[entry.index].toLowerCase()}`;
            if (!words.every(word => haystack.includes(word))) continue;
            const rank = name === query ? 0 : name.startsWith(query) ? 1 : name.includes(query) ? 2
                : aliases.includes(query) ? entry.target ? 3 : 4 : 5;
            ranked.push({ entry, rank });
        }
        ranked.sort((a, b) => a.rank - b.rank || a.entry.index - b.entry.index);
        return ranked.map(result => result.entry);
    }

    function open(initialText) {
        input.text = initialText;
        input.cursorPosition = input.length;
        visible = true;
        results.currentIndex = 0;
        results.positionViewAtBeginning();
        input.forceActiveFocus();
    }

    function dismiss() {
        visible = false;
        dismissed();
    }

    function pick(entry) {
        if (!entry) return;
        visible = false;
        picked(entry);
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.scrim
        HoverHandler { blocking: true }
        MouseArea {
            anchors.fill: parent
            onClicked: mouse => {
                if (!panel.contains(mapToItem(panel, mouse.x, mouse.y))) root.dismiss();
            }
            onWheel: wheel => wheel.accepted = true
        }
    }

    Rectangle {
        id: panel
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.max(32, parent.height * 0.13)
        width: Math.min(720, parent.width - 64)
        height: content.height + 56
        radius: Theme.corner(34)
        color: Theme.s1
        border { width: 1; color: Theme.s3 }

        Column {
            id: content
            x: 28
            y: 28
            width: parent.width - 56
            spacing: 16

            Rectangle {
                width: parent.width
                height: 64
                radius: Theme.corner(32)
                color: Theme.s2
                Icon {
                    id: lens
                    x: 22
                    anchors.verticalCenter: parent.verticalCenter
                    text: "\u{F0349}"
                    font.pixelSize: 23
                    color: Theme.grey
                }
                TextInput {
                    id: input
                    anchors { left: lens.right; leftMargin: 16; right: parent.right; rightMargin: 22; verticalCenter: parent.verticalCenter }
                    font { family: Theme.ui; pixelSize: 26 }
                    color: Theme.fg
                    selectionColor: Theme.s3
                    clip: true
                    Accessible.name: "Search settings"
                    cursorDelegate: Rectangle {
                        width: 2
                        color: Theme.accent
                    }
                    Text {
                        visible: !input.displayText
                        text: "Search settings"
                        font: input.font
                        color: Theme.grey
                    }
                    Keys.onPressed: e => {
                        if (e.key === Qt.Key_Escape) root.dismiss();
                        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) root.pick(root.matches[results.currentIndex]);
                        else if (e.key === Qt.Key_Up || e.key === Qt.Key_Backtab) results.decrementCurrentIndex();
                        else if (e.key === Qt.Key_Down || e.key === Qt.Key_Tab) results.incrementCurrentIndex();
                        else return;
                        e.accepted = true;
                    }
                }
            }

            ListView {
                id: results
                width: parent.width
                height: Math.min(5, Math.max(1, count)) * 64
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                keyNavigationEnabled: false
                model: root.matches
                onModelChanged: {
                    currentIndex = 0;
                    positionViewAtBeginning();
                }

                Lb { anchors.centerIn: parent; visible: results.count === 0; text: "no matching settings"; px: 16 }

                delegate: Rectangle {
                    id: row
                    required property var modelData
                    readonly property bool selected: ListView.isCurrentItem
                    width: ListView.view.width
                    height: 64
                    radius: Theme.corner(18)
                    color: selected || hover.hovered ? Theme.s2 : "transparent"

                    Rectangle {
                        x: 18
                        anchors.verticalCenter: parent.verticalCenter
                        width: 8
                        height: 8
                        radius: 4
                        visible: row.selected
                        color: Theme.fg
                    }
                    Column {
                        anchors { left: parent.left; leftMargin: 42; right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter }
                        spacing: 3
                        Text {
                            width: parent.width
                            text: row.modelData.title
                            elide: Text.ElideRight
                            font { family: Theme.mono; pixelSize: 20; letterSpacing: 2 }
                            color: Theme.fg
                        }
                        Text {
                            width: parent.width
                            text: row.modelData.detail
                            elide: Text.ElideRight
                            font { family: Theme.ui; pixelSize: 19 }
                            color: Theme.grey
                        }
                    }
                    TapHandler { onTapped: root.pick(row.modelData) }
                    HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
                }
            }
        }
    }
}
