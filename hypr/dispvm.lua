-- Borders for Disposable VM windows (jampick.dispvm): red for the browsers,
-- purple for Tor Browser.
--
-- The "[DISP 1234] ", "[DISP VPN 1234] ", "[DISP TOR 1234] " and
-- "[DISP TOR VPN 1234] " title prefixes are added on the host by waypipe, so a
-- page inside the VM cannot take them off. Hyprland matches a title rule
-- against the whole title, hence the trailing ".*".
--
-- Load it from ~/.config/hypr/hyprland.lua:
--   dofile(os.getenv("HOME") .. "/.config/omarchy/plugins/jampick.dispvm/hypr/dispvm.lua")
local function border(name, title, color, dim)
  hl.window_rule({ name = name .. "-size", match = { title = title }, border_size = 6 })
  hl.window_rule({ name = name .. "-active", match = { title = title, focus = true }, border_color = color })
  hl.window_rule({ name = name .. "-inactive", match = { title = title, focus = false }, border_color = dim })
end

border("dispvm", "^\\[DISP( VPN)?( [0-9]{4})?\\] .*", "rgb(ff2d2d)", "rgb(8a1c1c)")
-- Tor's own purple (#7d4698), and a darker one for unfocused windows.
border("dispvm-tor", "^\\[DISP TOR( VPN)?( [0-9]{4})?\\] .*", "rgb(7d4698)", "rgb(40244e)")
