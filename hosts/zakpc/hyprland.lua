hl.monitor({
    output = "",
    mode = "preferred",
    position = "auto",
    scale = "auto",
})

hl.config({
    general = {
        layout = "monocle",
        gaps_in = 0,
        gaps_out = 0,
        border_size = 0,
    },
    decoration = {
        rounding = 0,
    },
    input = {
        kb_layout = "gb",
        kb_options = "caps:escape",
        follow_mouse = 0,
    },
})

hl.device({name = "zak's-mouse", natural_scroll = true})
hl.device({name = "magic-mouse-momentum", natural_scroll = true})

local next_window = hl.dsp.layout("cyclenext")
local previous_window = hl.dsp.layout("cycleprev")
hl.bind("ALT + O", next_window)
hl.bind("ALT + I", previous_window)
hl.bind("ALT + X", hl.dsp.window.close())

hl.bind("ALT + T", hl.dsp.exec_cmd("ghostty"))
hl.bind("ALT + B", hl.dsp.exec_cmd("ardia"))
hl.bind("ALT + D", hl.dsp.exec_cmd("thunar"))
hl.bind("ALT + E", hl.dsp.exec_cmd("zeditor"))
hl.bind("SUPER + Space", hl.dsp.exec_cmd("rofi -show drun"))
hl.bind("SUPER + comma", hl.dsp.exec_cmd("control-centre"))
hl.bind("SUPER + SHIFT + Q", hl.dsp.exit())

for workspace = 1, 9 do
    hl.bind("ALT + " .. workspace, hl.dsp.focus({ workspace = workspace }))
    hl.bind("ALT + SHIFT + " .. workspace, hl.dsp.window.move({ workspace = workspace }))
end

-- Apple top row. Keep the regular Fn+F1 through Fn+F12 keys available.
local function media_key(key, command, repeatable)
    hl.bind(key, hl.dsp.exec_cmd(command), { repeating = repeatable or false })
end

-- Match the software brightness range in Control Centre.
local function brightness(step)
    return "level=$(hyprctl hyprsunset gamma) || exit 1; "
        .. "level=$((level + " .. step .. ")); "
        .. "if [ $level -lt 20 ]; then level=20; elif [ $level -gt 100 ]; then level=100; fi; "
        .. "hyprctl hyprsunset gamma $level"
end

media_key("XF86MonBrightnessDown", brightness(-5), true)
media_key("XF86MonBrightnessUp", brightness(5), true)
-- KEY_SCALE, KEY_ALL_APPLICATIONS and KEY_SEARCH (evdev codes plus 8).
media_key("code:128", "rofi -show window -show-icons -display-window 'Switch to'")
media_key("code:212", "rofi -show drun")
media_key("code:225", "rofi -show drun")
media_key("XF86AudioPrev", "playerctl previous")
media_key("XF86AudioPlay", "playerctl play-pause")
media_key("XF86AudioNext", "playerctl next")
media_key("XF86AudioMute", "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle")
media_key("XF86AudioLowerVolume", "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-", true)
media_key("XF86AudioRaiseVolume", "wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+", true)
