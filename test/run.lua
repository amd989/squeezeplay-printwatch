-- On-device test runner. Each name in test/all.lua is a module returning
-- { test_name = function(T) ... end, ... }.
local function deepeq(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do if not deepeq(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

local function show(v)
  if type(v) == "string" then return string.format("%q", v) end
  return tostring(v)
end

local T = {}
function T.eq(actual, expected, msg)
  if not deepeq(actual, expected) then
    error((msg and (msg .. ": ") or "") .. "expected " .. show(expected) .. ", got " .. show(actual), 2)
  end
end
function T.ok(v, msg)
  if not v then error(msg or "expected truthy value", 2) end
end
function T.near(a, b, eps, msg)
  if type(a) ~= "number" or type(b) ~= "number" or math.abs(a - b) > eps then
    error((msg and (msg .. ": ") or "") .. "expected " .. tostring(b) .. " +/- " .. tostring(eps) .. ", got " .. tostring(a), 2)
  end
end

local passed, failed = 0, 0
local names = dofile("test/all.lua")
for _, modname in ipairs(names) do
  local ok, mod = pcall(dofile, "test/" .. modname .. ".lua")
  if not ok then
    failed = failed + 1
    print("FAIL " .. modname .. ": " .. tostring(mod))
  else
    local keys = {}
    for k in pairs(mod) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
      local rok, err = pcall(mod[k], T)
      if rok then
        passed = passed + 1
        print("PASS " .. k)
      else
        failed = failed + 1
        print("FAIL " .. k .. ": " .. tostring(err))
      end
    end
  end
end
print(passed .. " passed, " .. failed .. " failed")
if failed > 0 then os.exit(1) end
