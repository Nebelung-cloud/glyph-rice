local vars = require("variables")

local function wsaction(action, range, i)
    return function()
        local activews = hl.get_active_workspace()
        if activews then
            local id = activews.id
            local s  = (i - 1) * 10 + (id % 10)
            local t  = math.floor((id - 1) / 10) * 10 + i
            local z  = (range == "group") and s or t

            if action == "move" then
                return hl.dispatch(hl.dsp.window.move({ workspace = z }))
            else
                return hl.dispatch(hl.dsp.focus({ workspace = z }))
            end
        end
    end
end

local function resize_by_screen(x, y)
    local screen = hl.get_active_monitor()
    if screen and type(screen.width) == "number" and type(screen.height) == "number" then
        if not (x == 0 and y == 0) then
            local scale = (type(screen.scale) == "number" and screen.scale > 0) and screen.scale or 1
            local sw = screen.width / scale
            local sh = screen.height / scale
            local w = (x and x > 0) and math.floor(sw * x / 100) or math.floor(sw)
            local h = (y and y > 0) and math.floor(sh * y / 100) or math.floor(sh)
            return { x = w, y = h, relative = false }
        end
    end
end

local function resize_active_window(x, y)
    local win = hl.get_active_window()
    if win and win.size then
        local w = (win.size.x * (x / 100)) or 800
        local h = (win.size.y * (y / 100)) or 600

        return { x = w, y = h, relative = true }
    end
end

local function resizer(window, pattern, x_percent, y_percent, actions, exact)
    if (window and window.title) and string.find(window.title, pattern, 1, exact) then
        local disp = (type(actions) == "table") and actions or { actions }
        for _, x in ipairs(disp) do
            hl.dispatch(x)
        end

        hl.dispatch(hl.dsp.window.resize(resize_by_screen(x_percent, y_percent)))
        hl.dispatch(hl.dsp.window.set_prop({ prop = "keep_aspect_ratio", value = "true" }))
    end
end

local function move_actions(win)
    local screen = (win and win.monitor) or hl.get_active_monitor()

    if screen and screen.width and screen.height and win and win.size and win.size.y > 0 then
        local scale          = (type(screen.scale) == "number" and screen.scale > 0) and screen.scale or 1
        local monitor_height = screen.height / scale
        local monitor_width  = screen.width / scale

        local scale_factor   = (monitor_height / 4) / win.size.y

        local target_width   = win.size.x * scale_factor
        local target_height  = win.size.y * scale_factor

        local x_resize       = math.floor(math.max(200, target_width))
        local y_resize       = math.floor(math.max(150, target_height))

        local offset         = math.min(monitor_width, monitor_height) * 0.03

        local move_x         = math.floor(screen.x + monitor_width - x_resize - offset)
        local move_y         = math.floor(screen.y + monitor_height - y_resize - offset)

        return {
            hl.dsp.window.resize({ x = x_resize, y = y_resize, window = win }),
            hl.dsp.window.move({ x = move_x, y = move_y, relative = false, window = win }),
        }
    end
end

local state = os.getenv("XDG_STATE_HOME")
local config = os.getenv("XDG_CONFIG_HOME")
local data_home = os.getenv("XDG_DATA_HOME")
local data_dirs = os.getenv("XDG_DATA_DIRS")
local home = os.getenv("HOME")
local app_dir = ((state and state ~= "") and state or home .. "/.local/state") .. "/rice/glyph-apps/"
local system_apps_path = "/quickshell/glyph/prefs/system-apps.py"

local system_apps_script = (function()
    if config and config ~= "" then
        local path = config .. system_apps_path
        local file = io.open(path, "r")
        if file then
            file:close()
            return path
        end
    end
    return home .. "/.config" .. system_apps_path
end)()

local desktop_app_dirs = (function()
    local dirs = { ((data_home and data_home ~= "") and data_home or home .. "/.local/share") .. "/applications" }
    local raw = (data_dirs and data_dirs ~= "") and data_dirs or "/usr/local/share:/usr/share"
    for dir in raw:gmatch("[^:]+") do
        if dir ~= "" then dirs[#dirs + 1] = dir .. "/applications" end
    end
    return dirs
end)()

local function desktop_uses_terminal(id)
    local name = id:sub(-8) == ".desktop" and id or (id .. ".desktop")
    for _, dir in ipairs(desktop_app_dirs) do
        local f = io.open(dir .. "/" .. name, "r")
        if f then
            local in_entry = false
            local term = false
            for line in f:lines() do
                if line:sub(1, 1) == "[" then
                    if in_entry then break end
                    in_entry = (line == "[Desktop Entry]")
                elseif in_entry and line:match("^Terminal%s*=%s*true%s*$") then
                    term = true
                    break
                end
            end
            f:close()
            return true, term
        end
    end
    return false, false
end

local function shell_arg(value)
    return "'" .. value:gsub("'", "'\\''") .. "'"
end

-- Prefs writes desktop IDs; read them on press so changes need no Hyprland reload.
-- Non-terminal desktop IDs launch directly via gtk-launch (~15 ms) instead of Python+PyGObject (~145 ms).
local function launch_app(role, fallback)
    local file = io.open(app_dir .. role, "r")
    local id
    if file then
        id = file:read("*l")
        file:close()
    end
    if id and id ~= "" then
        local helper = "python3 " .. shell_arg(system_apps_script)
        local command
        if id == "/system" then
            command = helper .. " launch " .. shell_arg(role)
        else
            local found, is_term = desktop_uses_terminal(id)
            local desktop = id:sub(-8) == ".desktop" and id or (id .. ".desktop")
            if found and not is_term then
                command = "(gtk-launch -- " .. shell_arg(desktop) .. " || " .. helper .. " launch-id " .. shell_arg(id) .. ")"
            else
                command = "(" .. helper .. " launch-id " .. shell_arg(id) .. " || gtk-launch -- " .. shell_arg(desktop) .. ")"
            end
        end
        local has_fallback = fallback and fallback ~= ""
        hl.exec_cmd(has_fallback and (command .. " || (" .. fallback .. ")") or command)
    elseif fallback and fallback ~= "" then
        hl.exec_cmd(fallback)
    end
end

-- special ws: открыть/закрыть, а если там пусто — запустить выбранную программу.
local function toggle_special(name)
    return function()
        local empty = true
        for _, ws in ipairs(hl.get_workspaces()) do
            if ws.name == "special:" .. name and ws.windows > 0 then
                empty = false
                break
            end
        end
        -- сначала показать, потом запускать: hypr открывает окно там, где был фокус в момент запуска,
        -- и при обратном порядке прятал воркспейс, едва окно появится
        hl.dispatch(hl.dsp.workspace.toggle_special(name))
        if empty then launch_app(name, vars.apps[name]) end
    end
end

-- запись экрана gpu-screen-recorder: тот же бинд ещё раз — стоп; маркер glyph-rec будит Sys.qml без опроса
local function record(region, sound)
    return function()
        local mon = hl.get_active_monitor()
        local audio = sound and " -a default_output" or ""
        local pick = region
            and 'r="$(slurp -f %wx%h+%x+%y)" || exit 0; set -- -w region -region "$r"'
            or ("set -- -w " .. shell_arg((mon and mon.name) or "screen"))
        hl.exec_cmd(
            'm="${XDG_RUNTIME_DIR:-/tmp}/glyph-rec"; pat=\'^([^[:space:]]*/)?gpu-screen-recorder([[:space:]]|$)\'; '
            .. 'if pkill -INT -f "$pat"; then i=0; while pgrep -f "$pat" >/dev/null && [ $i -lt 50 ]; do sleep 0.1; i=$((i+1)); done; : > "$m"; exit 0; fi; '
            .. 'command -v gpu-screen-recorder >/dev/null || { notify-send -a "rec" "Recording unavailable" "gpu-screen-recorder not installed"; exit 1; }; '
            .. pick .. '; '
            .. 'd="$(xdg-user-dir VIDEOS 2>/dev/null || echo "$HOME/Videos")"; mkdir -p "$d"; '
            .. 'gpu-screen-recorder "$@"' .. audio .. ' -o "$d/rec-$(date +%F_%H-%M-%S).mp4" & sleep 0.15; : > "$m"; wait; : > "$m"'
        )
    end
end

return {
    launch_app           = launch_app,
    toggle_special       = toggle_special,
    record               = record,
    resizer              = resizer,
    resize_by_screen     = resize_by_screen,
    resize_active_window = resize_active_window,
    wsaction             = wsaction,
    move_actions         = move_actions,
    shell_arg            = shell_arg,
}
