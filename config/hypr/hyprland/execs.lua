local vars = require("variables")
local fn   = require("hyprland.functions")

hl.on("hyprland.start", function()
    -- Shell: тот, что выбран в rice
    hl.exec_cmd(vars.rice .. " start")

    -- во вложенной сессии системные демоны уже работают снаружи
    if vars.nested then return end

    -- Keyring and auth
    hl.exec_cmd('pgrep -u "$USER" -x gnome-keyring-d >/dev/null || gnome-keyring-daemon --start --components=secrets')
    hl.exec_cmd('sh -c \'for p in /usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1 /usr/libexec/polkit-gnome-authentication-agent-1; do [ -x "$p" ] && exec "$p"; done\'')

    -- Bluetooth agent: без него BlueZ не спросит код сопряжения, и наушники вроде Ear (3) не спарятся из Quick
    hl.exec_cmd("blueman-applet")

    -- Clipboard history (ограничиваем базу, чтобы не раздувалась бесконечно)
    hl.exec_cmd("wl-paste --type text --watch cliphist -max-items 200 store")
    hl.exec_cmd("wl-paste --type image --watch cliphist -max-items 200 store")

    -- Auto delete trash 30 days old (отложено, чтобы не тормозить логин; -f без интерактивного вопроса)
    hl.exec_cmd("sh -c 'sleep 90 && exec trash-empty -f 30'")

    -- Cursors (одним вызовом вместо 3)
    hl.exec_cmd(
        "sh -c 'hyprctl setcursor " .. vars.cursorTheme .. " " .. vars.cursorSize
        .. "; gsettings set org.gnome.desktop.interface cursor-theme " .. vars.cursorTheme
        .. "; gsettings set org.gnome.desktop.interface cursor-size " .. vars.cursorSize .. "'"
    )

    -- Forward bluetooth media commands to MPRIS
    hl.exec_cmd("mpris-proxy")

    -- hypridle поднимает шелл (Rules.idle): тайминги из house rules → ~/.config/demonshot/hypridle.conf
end)

-- Picture-in-Picture: быстрый выход на 99% нецелевых событий без IPC-запросов монитора;
-- Bitwarden перенесён в нативный hl.window_rule в rules.lua
local pip_handled = {}

local function handle_pip(win)
    if not (win and win.title) then return end
    if not win.title:find("Picture[- ]in[- ][Pp]icture") then return end
    local addr = win.address
    if addr and pip_handled[addr] then return end
    local pip = fn.move_actions(win)
    if not pip then return end
    if addr then pip_handled[addr] = true end
    for _, x in ipairs(pip) do
        hl.dispatch(x)
    end
    hl.dispatch(hl.dsp.window.set_prop({ prop = "keep_aspect_ratio", value = "true", window = win }))
end

hl.on("window.title", handle_pip)
hl.on("window.open", handle_pip)
hl.on("window.close", function(win)
    if win and win.address then pip_handled[win.address] = nil end
end)
