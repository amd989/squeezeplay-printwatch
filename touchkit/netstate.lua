-- Network state from sysfs/procfs, with an injected file reader.
local M = {}

function M.parseRoute(text)
  if type(text) ~= "string" then return false end
  for line in text:gmatch("[^\n]+") do
    local dest = line:match("^%S+%s+(%x+)")
    if dest == "00000000" then return true end
  end
  return false
end

local function linkUp(readFile, iface)
  local s = readFile("/sys/class/net/" .. iface .. "/carrier")
  if type(s) ~= "string" then return false end
  return s:match("^%s*(.-)%s*$") == "1"
end

-- Debug-only check (device tests without taking the Wi-Fi down): true while
-- `now` is before `untilT`, and only when `debug` is true. The caller treats
-- the Touch as offline then; the real network is never touched.
function M.simulatedOffline(debug, untilT, now)
  return debug == true and type(untilT) == "number" and type(now) == "number"
    and now < untilT
end

function M.online(readFile)
  if not (linkUp(readFile, "wlan0") or linkUp(readFile, "eth0")) then return false end
  return M.parseRoute(readFile("/proc/net/route"))
end

return M
