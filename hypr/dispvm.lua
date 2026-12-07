-- Red borders for Disposable VM windows (jampick.dispvm).
--
-- The "[DISP 1234] " and "[DISP VPN 1234] " title prefixes are added on the host by
-- waypipe, so a page inside the VM cannot take them off. Hyprland matches a
-- title rule against the whole title, hence the trailing ".*".
--
-- Load it from ~/.config/hypr/hyprland.lua:
--   dofile(os.getenv("HOME") .. "/.config/omarchy/plugins/jampick.dispvm/hypr/dispvm.lua")
local title = "^\\[DISP( VPN)?( [0-9]{4})?\\] .*"
hl.window_rule({ name = "dispvm-size", match = { title = title }, border_size = 6 })
hl.window_rule({ name = "dispvm-active", match = { title = title, focus = true }, border_color = "rgb(ff2d2d)" })
hl.window_rule({ name = "dispvm-inactive", match = { title = title, focus = false }, border_color = "rgb(8a1c1c)" })
