//@ pragma IconTheme Rice
// тема значков своя, а не из qtengine: не загрузился он — Qt ищет только в hicolor, и у kcalc и т.п. пустые круги (#11)
import QtQuick
import Quickshell
import Quickshell.Hyprland
import "bar"
import "buds"
import "cal"
import "charms"
import "clip"
import "deck"
import "glyph"
import "home"
import "launcher"
import "note"
import "power"
import "prefs"
import "quick"
import "settings"
import "shot"
import "vpn"
import "wall"

// glyph: rice в духе nothing os. Дом на обоях, бар, лаунчер, быстрые настройки,
// Glyph-полосы по краям вместо OSD, остров уведомлений, меню питания, настройки, deck (дашборд снизу), буфер обмена, чары (эмодзи и символы), скриншоты, vpn, обои. Блокировка — отдельный процесс (lock.qml).
// Переключается с demonshot через `rice switch` / приложение Rice — бинды hypr общие (shell:*), каждый шелл берёт свои
ShellRoot {
    id: shell

    Launcher { id: launcher }
    Quick {
        id: quick
        onPowerRequested: power.open()
        onSettingsRequested: prefs.open()
        onPortalRequested: vpn.requestSignIn()
    }
    Power { id: power }
    Prefs { id: prefs; onWallRequested: walls.open() }
    Glyph {}
    Buds {}
    Cal { id: cal }
    Clip { id: clip }
    Note { id: note }
    Charms { id: charms }
    Deck { id: deck }
    Shot { id: shot }
    Vpn { id: vpn; wifiNetwork: quick.net }
    Walls { id: walls }

    Variants {
        model: Quickshell.screens
        Scope {
            id: s
            required property var modelData
            Back { screen: s.modelData }
            // бар и дом можно снять с экрана (настройки → display), обои остаются. Здесь, а не в окне: visible от своего
            // screen — петля (окно пересоздаётся, screen меняется)
            Home { screen: s.modelData; enabled: Theme.scr(s.modelData.name, "home") }
            Hot { screen: s.modelData; onTriggered: quick.peek() }
            Bar {
                screen: s.modelData
                visible: Theme.scr(s.modelData.name, "bar")
                onMarkClicked: launcher.toggle()
                onTrayClicked: quick.toggle()
                onPowerClicked: power.visible ? power.close() : power.open()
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
    readonly property bool needQuantize: !!Theme.wall && (Theme.state.tonesWall !== Theme.wall || !Theme.state.tones.length)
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
        function onUltraChanged() { Theme.applyHypr(); }
        function onGameChanged() { Theme.hypr([Rules.motionLua(), Theme.hyprLua()].join("\n")); }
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
    Shortcut { name: "power"; description: "power menu"; onPressed: power.visible ? power.close() : power.open() }
    Shortcut { name: "shot"; description: "screenshot"; onPressed: shot.open() }
    Shortcut { name: "pact"; description: "vpn: clash verge"; onPressed: vpn.toggle() }
    Shortcut { name: "clip"; description: "clipboard"; onPressed: clip.toggle() }
    Shortcut { name: "note"; description: "quick note"; onPressed: note.toggle() }
    Shortcut { name: "charms"; description: "emoji, kaomoji, symbols"; onPressed: charms.toggle() }
    Shortcut { name: "wall"; description: "wallpapers"; onPressed: walls.toggle() }
    Shortcut { name: "game"; description: "game mode"; onPressed: Rules.store.game = !Rules.store.game }

    component Shortcut: GlobalShortcut { appid: "shell" }
}
