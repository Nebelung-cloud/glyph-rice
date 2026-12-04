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

    function flat(s) {
        return String(s ?? "").replace(/\s+/g, " ").trim();
    }

    function time(s) {
        s = Math.max(0, Math.floor(s || 0));
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0");
    }

    // позицию mpris надо опрашивать
    Timer {
        running: root.playing
        interval: 500
        repeat: true
        onTriggered: root.position = root.player?.position ?? 0
    }

    // новый трек — позицию сразу, не ждать опроса
    readonly property string track: player ? `${player.trackArtist}\n${player.trackTitle}` : ""
    onTrackChanged: position = player?.position ?? 0
}
