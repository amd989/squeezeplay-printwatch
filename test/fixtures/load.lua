-- Reads test/fixtures/<name>.json relative to the working directory.
local json = require("json")

return function(name)
  local f = assert(io.open("test/fixtures/" .. name .. ".json", "r"))
  local s = f:read("*a")
  f:close()
  return json.decode(s)
end
