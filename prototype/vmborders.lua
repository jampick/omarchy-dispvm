-- Coloured borders for browser windows that run inside micro VMs (browservm).
-- The "[DISP] " and "[KEEP name] " title prefixes are added on the host by
-- waypipe, so a page inside the VM cannot take them off.
local function vm_border(name, title, color, dim)
  hl.window_rule({ name = name .. "-size", match = { title = title }, border_size = 6 })
  hl.window_rule({ name = name .. "-active", match = { title = title, focus = true }, border_color = color })
  hl.window_rule({ name = name .. "-inactive", match = { title = title, focus = false }, border_color = dim })
end

vm_border("vm-disposable", "^\\[DISP( VPN)?\\] .*", "rgb(ff2d2d)", "rgb(8a1c1c)")
vm_border("vm-persistent", "^\\[KEEP [A-Za-z0-9_-]+\\] .*", "rgb(2d8cff)", "rgb(1c4f8a)")
