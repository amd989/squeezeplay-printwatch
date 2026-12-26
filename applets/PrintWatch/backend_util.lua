-- Helpers shared by the backends.
local M = {}

-- JSON null decodes to a userdata sentinel on the device; treat it as absent.
function M.val(v)
  if v == nil or type(v) == "userdata" then return nil end
  return v
end

-- A decoded JSON object/array, or nil.
function M.tbl(v)
  v = M.val(v)
  if type(v) == "table" then return v end
  return nil
end

-- A number, or nil.
function M.num(v)
  v = M.val(v)
  if type(v) == "number" then return v end
  return nil
end

-- A non-empty string, or nil.
function M.str(v)
  v = M.val(v)
  if type(v) == "string" and v ~= "" then return v end
  return nil
end

-- Percent-encode a path, keeping "/" separators.
function M.urlencode(s)
  return (s:gsub("[^%w%-%._~/]", function(c) return string.format("%%%02X", c:byte()) end))
end

return M
