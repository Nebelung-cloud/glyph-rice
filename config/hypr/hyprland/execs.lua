local vars = require("variables")
local fn   = require("hyprland.functions")

hl.on("hyprland.start", function()
    -- Shell: тот, что выбран в rice
    hl.exec_cmd(vars.rice .. " start")

    -- во вложенной сессии системные демоны уже работают снаружи
    if vars.nested then return end

    -- Keyring and auth (--start идемпотентен и инициализирует уже запущенный PAM-демон)
    hl.exec_cmd("gnome-keyring-daemon --start --components=secrets")
    hl.exec_cmd('for p in /usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1 /usr/libexec/polkit-gnome-authentication-agent-1; do [ -x "$p" ] && exec "$p"; done')

    -- Bluetooth agent: без него BlueZ не спросит код сопряжения, и наушники вроде Ear (3) не спарятся из Quick
    hl.exec_cmd("blueman-applet")

    -- Clipboard history (ограничиваем базу, чтобы не раздувалась бесконечно)
    hl.exec_cmd("wl-paste --type text --watch cliphist -max-items 200 store")
    hl.exec_cmd("wl-paste --type image --watch cliphist -max-items 200 store")

    -- Auto delete trash 30 days old (отложено, чтобы не тормозить логин; -f без интерактивного вопроса)
    hl.exec_cmd("sleep 90 && exec trash-empty -f 30")

    -- Cursors (одним вызовом вместо 3; экранируем имя темы на случай пробелов в user.lua)
    local ct = fn.shell_arg(tostring(vars.cursorTheme))
    local cs = tostring(vars.cursorSize)
    hl.exec_cmd(
        "hyprctl setcursor " .. ct .. " " .. cs
        .. "; gsettings set org.gnome.desktop.interface cursor-theme " .. ct
        .. "; gsettings set org.gnome.desktop.interface cursor-size " .. cs
    )

    -- Forward bluetooth media commands to MPRIS
    hl.exec_cmd("mpris-proxy")

    -- hypridle поднимает шелл (Rules.idle): тайминги из house rules → ~/.config/demonshot/hypridle.conf
end)

-- Picture-in-Picture и pop-out Bitwarden (в Firefox/Zen меняет заголовок уже после создания окна):
-- быстрый выход на 99% нецелевых событий без IPC-запросов монитора
local handled_wins = {}

local function handle_special(win)
    if not (win and win.title) then return end
    local addr = win.address
    if addr and handled_wins[addr] then return end
    if win.title:find("Picture[- ]in[- ][Pp]icture") then
        local pip = fn.move_actions(win)
        if not pip then return end
        if addr then handled_wins[addr] = true end
        for _, x in ipairs(pip) do
            hl.dispatch(x)
        end
        hl.dispatch(hl.dsp.window.set_prop({ prop = "keep_aspect_ratio", value = "true", window = win }))
    elseif win.title:find("Bitwarden", 1, true) then
        if addr then handled_wins[addr] = true end
        hl.dispatch(hl.dsp.window.float({ action = "on", window = win }))
        hl.dispatch(hl.dsp.window.center({ window = win }))
        local sz = fn.resize_by_screen(20, 54)
        if sz then hl.dispatch(hl.dsp.window.resize(sz)) end
        hl.dispatch(hl.dsp.window.set_prop({ prop = "keep_aspect_ratio", value = "true", window = win }))
    end
end

hl.on("window.title", handle_special)
hl.on("window.open", handle_special)
hl.on("window.close", function(win)
    if win and win.address then handled_wins[win.address] = nil end
end)
