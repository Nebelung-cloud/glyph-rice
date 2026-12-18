pragma Singleton

import Quickshell
import Quickshell.Services.Mpris
import QtQuick

// активный плеер (играющий или первый)
Singleton {
    id: root

    readonly property var players: Mpris.players.values
    readonly property MprisPlayer player: players.find(p => p.isPlaying) ?? players[0] ?? null
    readonly property bool playing: player?.isPlaying ?? false
    // браузеры (x.com и т.п.) шлют в mpris переносы строк — без схлопывания Text с elide разъезжается
    readonly property string title: flat(player?.trackTitle)
    readonly property string artist: flat(player?.trackArtist)
    property real position: 0
    // позицию опрашиваем только пока виджет с полосой прогресса реально виден (Home/Deck), не в фоне и не в lock.qml
    property bool homeTracking: false
    property bool deckTracking: false
    readonly property bool trackPosition: homeTracking || deckTracking

    function flat(s) {
        return String(s ?? "").replace(/\s+/g, " ").trim();
    }

    function time(s) {
        s = Math.max(0, Math.floor(s || 0));
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0");
    }

    // позицию mpris надо опрашивать: шаг 1 с (time показывает целые секунды, Seg — 20–24 точки)
    Timer {
        running: root.playing && root.trackPosition
        interval: 1000
        repeat: true
        triggeredOnStart: true
        onTriggered: root.position = root.player?.position ?? 0
    }

    // новый трек — позицию сразу, не ждать опроса
    readonly property string track: player ? `${player.trackArtist}\n${player.trackTitle}` : ""
    onTrackChanged: position = player?.position ?? 0
    onTrackPositionChanged: if (trackPosition) position = player?.position ?? 0
}
