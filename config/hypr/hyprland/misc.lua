local scheme = require("scheme.demonshot")

hl.config({
    misc = {
        animate_manual_resizes       = false,
        animate_mouse_windowdragging = false,

        disable_hyprland_logo        = true,
        disable_splash_rendering     = true,
        force_default_wallpaper      = 0,
        -- VRR выключен по умолчанию: на части внешних HDMI-мониторов включение в fullscreen рвёт линк и гасит экран
        vrr                          = 0,

        on_focus_under_fullscreen    = 2,
        allow_session_lock_restore   = true,
        middle_click_paste           = false,
        focus_on_activate            = true,
        session_lock_xray            = true,

        mouse_move_enables_dpms      = true,
        key_press_enables_dpms       = true,

        background_color             = "rgb(" .. scheme.void .. ")",
    },

    -- без авто-HDR: окно Chromium/Electron в fullscreen переключало панель в HDR — модсет (экран моргает, ~1 с
    -- компоновщик стоит) и SDR в HDR темнее; direct_scanout = 2 обходит компоновщик в полноэкранных играх
    render = {
        cm_auto_hdr    = 0,
        direct_scanout = 2,
    },

    ecosystem = {
        no_update_news  = true,
        no_donation_nag = true,
    },

    debug = {
        error_position = 1
    }
})
