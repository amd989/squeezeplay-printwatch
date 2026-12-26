-- Small pure formatting helpers.
local M = {}

function M.duration(sec)
  if type(sec) ~= "number" or sec < 0 then return nil end
  local mins = math.floor(sec / 60)
  if mins < 1 then return "<1m" end
  local h = math.floor(mins / 60)
  if h > 0 then return string.format("%dh %dm", h, mins % 60) end
  return string.format("%dm", mins)
end

function M.clock(epoch)
  if type(epoch) ~= "number" then return nil end
  local t = os.date("*t", epoch)
  if not t or t.year < 2010 then return nil end
  return os.date("%H:%M", epoch)
end

-- Truncate to at most maxChars UTF-8 characters, ending in "..." when cut.
function M.ellipsize(s, maxChars)
  local starts = {}
  for p in s:gmatch("()[^\128-\191]") do starts[#starts + 1] = p end
  if #starts <= maxChars then return s end
  local keep = maxChars - 3
  if keep < 0 then keep = 0 end
  local cut = starts[keep + 1] - 1
  return s:sub(1, cut) .. "..."
end

return M
