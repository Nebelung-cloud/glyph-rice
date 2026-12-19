//@ pragma IconTheme Rice
// тема значков своя, а не из qtengine: не загрузился он — Qt ищет только в hicolor, и у kcalc и т.п. пустые круги (#11)
import QtQuick
import Quickshell
import Quickshell.Hyprland
import "bar"
import "buds"
import "deck"
import "glyph"
import "home"
import "note"
// import "prefs" и "shot" нужны для регистрации типов поддиректорий в движке QML при загрузке через LazyLoader по URL
import "prefs"
import "quick"
import "settings"
import "shot"
import "vpn"

// glyph: rice в духе nothing os. Дом на обоях, бар, лаунчер, быстрые настройки,
// Glyph-полосы по краям вместо OSD, остров уведомлений, меню питания, настройки, deck (дашборд снизу), буфер обмена, чары (эмодзи и символы), скриншоты, vpn, обои. Блокировка — отдельный процесс (lock.qml).
// Переключается с demonshot через `rice switch` / приложение Rice — бинды hypr общие (shell:*), каждый шелл берёт свои
ShellRoot {
    id: shell

    // все попапы грузятся по URL через LazyLoader только при открытии (Prefs 1.8k LOC, charms.js 286 KB, Shot+Editor,
    // Quick и т.д. не парсятся на старте) и выгружаются после закрытия — 0 MB удержанной памяти и текстур в простое
    LazyPanel { id: launcher; url: "launcher/Launcher.qml"; unloadDelay: 60000 }
    LazyPanel {
        id: quick
        url: "quick/Quick.qml"
        unloadDelay: 15000
        property var peekTarget: null
        function peek(targetScreen) {
            cancelUnload();
            if (item) { item.peek(targetScreen); return; }
            peekTarget = targetScreen;
            pending = "peek";
            loaded = true;
        }
    }
    Connections {
        target: quick.item
        ignoreUnknownSignals: true
        function onPowerRequested() { power.open(); }
        function onSettingsRequested() { prefs.open(); }
        function onMirrorRequested() { webcam.toggle(); }
        function onPortalRequested() { vpn.requestSignIn(); }
    }
    LazyPanel { id: power; url: "power/Power.qml" }
    property int lastPrefsSel: 0
    LazyPanel { id: prefs; url: "prefs/Prefs.qml"; keepAlive: !!(item?.authorizing) }
    Connections {
        target: prefs.item
        ignoreUnknownSignals: true
        function onWallRequested() { walls.open(); }
        function onSelChanged() { if (prefs.item) shell.lastPrefsSel = prefs.item.sel; }
    }
    Glyph {}
    Buds {}
    LazyPanel { id: cal; url: "cal/Cal.qml" }
    LazyPanel { id: clip; url: "clip/Clip.qml" }
    NoteReminders { id: noteReminders }
    LazyPanel { id: note; url: "note/Note.qml"; keepAlive: !!(item?.busy) }
    LazyPanel { id: charms; url: "charms/Charms.qml" }
    Deck { id: deck }
    LazyPanel { id: shot; url: "shot/Shot.qml"; keepAlive: !!(item?.visible) }
    Vpn { id: vpn; wifiNetwork: Sys.wifiNet }
    LazyPanel {
        id: webcam
        url: "mirror/Mirror.qml"
        onLoadFailed: Quickshell.execDetached(["notify-send", "-a", "Glyph", "Mirror unavailable", "Install qt6-multimedia and a backend (e.g. qt6-multimedia-ffmpeg)"])
    }
    LazyPanel { id: walls; url: "wall/Walls.qml" }

    Variants {
        model: Quickshell.screens
        Scope {
            id: s
            required property var modelData
            Back { screen: s.modelData }
            // бар и дом можно снять с экрана (настройки → display), обои остаются. Здесь, а не в окне: visible от своего
            // screen — петля (окно пересоздаётся, screen меняется)
            Home { screen: s.modelData; enabled: Theme.scr(s.modelData.name, "home") }
            Hot { screen: s.modelData; suppressed: quick.visible; onTriggered: targetScreen => quick.peek(targetScreen) }
            Bar {
                screen: s.modelData
                visible: Theme.scr(s.modelData.name, "bar")
                onMarkClicked: launcher.toggle()
                onTrayClicked: quick.toggle()
                onPowerClicked: power.toggle()
                onClockClicked: cal.toggle()
            }
        }
    }

    // hypr как у demonshot: его Rules (settings/Rules.qml, тот же ~/.config/demonshot/rules.json) ставит монитор, ввод,
    // движение, ночник и hypridle; сверху Theme.apply — свои цвета рамок, скругление и kitty. Его же зовём при смене темы
    Component.onCompleted: {
        termGlass = Theme.isGlass("term");
        hypr(true);
        if (Theme.state.paint) Theme.apps(true); // rice start ставит ссылки на term/ — цвет надо вернуть
        Rules.night(true);
        Rules.idle();
    }
    // прогреваем ленивый скан .desktop после старта, чтобы первое открытие лаунчера сразу показывало список приложений
    Timer { running: true; interval: 1500; onTriggered: void DesktopEntries.applications.values.length }
    // то, что живёт в конфиге hypr. Он перечитывает его сам: сохранили любой файл hypr (ссылки живые — и git pull, и смена
    // ветки), hyprctl reload — и возвращает умолчания variables.lua: рамки demonshot, монитор, ввод, анимации. Накладываем
    // своё заново одним батченым hyprctl eval. Ночник и hypridle — свои процессы, reload их не трогает
    function hypr(boot) {
        Rules.monitor();
        Theme.hypr([Rules.inputLua(), Rules.motionLua(), Theme.hyprLua()].join("\n"));
        Theme.applyKitty(!!boot);
    }
    Connections {
        target: Hyprland
        function onRawEvent(e) { if (e.name === "configreloaded") shell.hypr(false); }
    }
    // подключили экран — его масштаб и герцы из prefs → display (Rules.store.outs)
    Connections {
        target: Quickshell
        function onScreensChanged() { Rules.monitor(true); }
    }
    Connections {
        target: Theme
        function onGreysChanged() { paint.restart(); }
    }
    // сменились тема или цвет (style, новые обои) — окна, kitty, gtk и qt. Через 300 мс: тона новых обоев приходят не сразу,
    // а gtk не стоит дёргать дважды
    Timer { id: paint; interval: 300; onTriggered: { Theme.apply(); Theme.apps(); } }
    // тона обоев (Theme.pick) — здесь, не в Theme: его грузит и лок, ему хватает готовых из glyph.json.
    // Запускаем только когда обои реально сменились (tonesWall !== Theme.wall), а не на каждом старте шелла
    readonly property bool needQuantize: !!Theme.wall && Theme.state.tonesWall !== Theme.wall
    ColorQuantizer {
        source: shell.needQuantize ? Theme.url(Theme.wallSrc(Theme.wall)) : ""
        depth: 4
        rescaleSize: 64
        onColorsChanged: {
            if (!colors.length || !shell.needQuantize) return;
            const t = Theme.pick(colors);
            Theme.state.tonesWall = Theme.wall;
            if (t.join() === Theme.state.tones.join()) return;
            Theme.state.tones = t;
            Theme.state.paintAt = 0;
        }
    }
    property bool termGlass: false
    Connections {
        target: Theme.state
        function onRoundingChanged() { Theme.applyHypr(); }
        function onGlassChanged() {
            const on = Theme.isGlass("term");
            if (on === shell.termGlass) return;
            shell.termGlass = on;
            Theme.apply();
        }
        function onGlassAlphaChanged() { if (Theme.isGlass("term")) Theme.applyKitty(); }
        function onNotifyCapsLockChanged() { if (Theme.state.notifyCapsLock) Sys.refreshKeyboard(); }
        function onNotifyNumLockChanged() { if (Theme.state.notifyNumLock) Sys.refreshKeyboard(); }
    }
    // режим ultra включает/снимает blur и тени поверх настроек — окна перекрасить (герцы и движение ставит сам Rules.setMode).
    // Игровой — то же и ещё анимации
    Connections {
        target: Rules.store
        function onUltraChanged() { Theme.applyHypr(); if (Theme.isGlass("term")) Theme.applyKitty(); }
        function onGameChanged() { Theme.hypr([Rules.motionLua(), Theme.hyprLua()].join("\n")); if (Theme.isGlass("term")) Theme.applyKitty(); }
    }

    // тап Super — лаунчер на отпускании; любой Super+<key> по пути шлёт interrupt, и лаунчер не открывается
    property bool interrupted: false
    Shortcut {
        name: "launcher"
        description: "launcher (tap Super)"
        onReleased: {
            if (!shell.interrupted) launcher.toggle();
            shell.interrupted = false;
        }
    }
    Shortcut { name: "launcherArm"; description: "Super pressed — reset interrupt"; onPressed: shell.interrupted = false }
    Shortcut { name: "launcherInterrupt"; description: "Super+<key> — don't open the launcher"; onPressed: shell.interrupted = true }
    // Super+Space (алтарь у demonshot) — deck, дашборд снизу: лаунчер и так на тапе Super
    Shortcut { name: "altar"; description: "deck: bottom dashboard"; onPressed: deck.toggle() }
    Shortcut { name: "quick"; description: "quick settings"; onPressed: quick.toggle() }
    Shortcut { name: "ward"; description: "quick settings"; onPressed: quick.toggle() } // Super+N у demonshot — те же тумблеры
    Shortcut { name: "settings"; description: "settings"; onPressed: prefs.toggle() }
    Shortcut { name: "keyboardLocks"; description: "refresh Caps Lock and Num Lock"; onReleased: if (Theme.state.notifyCapsLock || Theme.state.notifyNumLock) Sys.refreshKeyboard() }
    Shortcut { name: "power"; description: "power menu"; onPressed: power.toggle() }
    Shortcut { name: "shot"; description: "screenshot"; onPressed: shot.open() }
    Shortcut { name: "pact"; description: "vpn: clash verge"; onPressed: vpn.toggle() }
    Shortcut { name: "clip"; description: "clipboard"; onPressed: clip.toggle() }
    Shortcut { name: "note"; description: "quick note"; onPressed: note.toggle() }
    Shortcut { name: "charms"; description: "emoji, kaomoji, symbols"; onPressed: charms.toggle() }
    Shortcut { name: "mirror"; description: "webcam mirror"; onPressed: webcam.toggle() }
    Shortcut { name: "wall"; description: "wallpapers"; onPressed: walls.toggle() }
    Shortcut { name: "game"; description: "game mode"; onPressed: Rules.store.game = !Rules.store.game }

    component Shortcut: GlobalShortcut { appid: "shell" }

    // обёртка над URL-LazyLoader: подгружает попап по первому открытию и выгружает через unloadDelay после скрытия
    component LazyPanel: Scope {
        id: lp
        required property string url
        property bool keepAlive: false
        property int unloadDelay: 350
        property bool loaded: false
        property string pending: ""
        signal loadFailed()
        readonly property var item: loader.item
        readonly property bool visible: !!loader.item?.visible

        function cancelUnload() { unloadT.stop(); }
        function checkFailed() {
            if (lp.loaded && !loader.loading && !loader.item) {
                lp.loaded = false;
                lp.pending = "";
                lp.loadFailed();
            }
        }
        onLoadedChanged: if (loaded) Qt.callLater(checkFailed)
        function open() {
            unloadT.stop();
            if (loader.item) { loader.item.open(); return; }
            pending = "open";
            loaded = true;
        }
        function close() {
            pending = "";
            if (loader.item) {
                loader.item.close();
                maybeUnload();
            }
        }
        function toggle() {
            unloadT.stop();
            if (loader.item) {
                loader.item.toggle();
                maybeUnload();
                return;
            }
            pending = "open";
            loaded = true;
        }
        function maybeUnload() {
            if (loader.item && !loader.item.visible && !lp.pending && !lp.keepAlive) unloadT.restart();
            else unloadT.stop();
        }
        onKeepAliveChanged: maybeUnload()

        LazyLoader {
            id: loader
            active: lp.loaded
            source: Qt.resolvedUrl(lp.url)
            onLoadingChanged: if (!loading) lp.checkFailed()
            onItemChanged: {
                if (!item) return;
                if (lp === note) item.reminders = noteReminders;
                if (lp === webcam) item.settings = Theme.state;
                if (lp === prefs && item.sel !== undefined) item.sel = shell.lastPrefsSel;
                if (lp.pending === "open") {
                    lp.pending = "";
                    item.open();
                } else if (lp.pending === "peek") {
                    const target = lp.peekTarget;
                    lp.peekTarget = null;
                    lp.pending = "";
                    item.peek(target);
                } else {
                    lp.maybeUnload();
                }
            }
        }
        Connections {
            target: loader.item
            ignoreUnknownSignals: true
            function onVisibleChanged() { lp.maybeUnload(); }
        }
        Timer {
            id: unloadT
            interval: lp.unloadDelay
            onTriggered: if (loader.item && !loader.item.visible && !lp.pending && !lp.keepAlive) lp.loaded = false
        }
    }
}
