-- Pure helpers for the printer setup screens (settingsui.lua): the scan's
-- probe list and request adapter, default names, result rows, input checks.
-- No jive here, so it runs in the unit tests.
local devices = require("applets.PrintWatch.touchkit_devices")

local M = {}

-- Backends in scan order. Moonraker (7125) is probed first: a timeout on a
-- host's first probe ends that host (R14).
M.ORDER = { "moonraker", "prusalink", "octoprint", "mariner" }

M.LABEL = { moonraker = "Moonraker", prusalink = "PrusaLink", octoprint = "OctoPrint", mariner = "Mariner" }

-- Credential prompts per type, in prompt order. PrusaLink takes either an
-- API key or a Digest username and password (see M.skipField).
local CREDENTIALS = { prusalink = { "apikey", "user", "pass" }, octoprint = { "apikey" } }

local function trim(s)
  return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end

-- The scan's probe list: { type, port, path, match } per probe, flattened
-- from each backend's probes (or its single probe), in M.ORDER.
function M.probes(backends)
  local out = {}
  for _, key in ipairs(M.ORDER) do
    local b = backends[key]
    if b then
      for _, p in ipairs(b.probes or { b.probe }) do
        out[#out + 1] = { type = key, port = p.port, path = p.path, match = p.match }
      end
    end
  end
  return out
end

-- touchkit.scan's request(host, port, path, cb) on top of http.request:
-- cb(code, decodedBodyOrNil, headers) for any HTTP answer, else
-- cb(nil, reason) with reason "timeout" when the request timed out.
-- Each probe uses a one-off socket (close = true).
function M.scanRequest(request, decode, timeout)
  return function(host, port, path, cb)
    local o = { host = host, port = port, path = path, timeout = timeout, close = true }
    local ok, err = pcall(request, o, function(code, body, headers, e)
      if type(code) == "number" then
        local value
        if type(body) == "string" and body ~= "" then
          local dok, v = pcall(decode, body)
          if dok and type(v) == "table" then value = v end
        end
        return cb(code, value, headers or {})
      end
      if e == "timeout" then return cb(nil, "timeout") end
      cb(nil, e and tostring(e) or "error")
    end)
    if not ok then cb(nil, "request error: " .. tostring(err)) end
  end
end

-- Name offered for a new printer: the hostname the printer reported, else
-- the type plus the last part of the address ("Mariner 59").
function M.defaultName(r)
  if type(r.hostname) == "string" then
    local h = trim(r.hostname)
    if h ~= "" then return h end
  end
  local label = M.LABEL[r.type] or tostring(r.type)
  local octet = string.match(tostring(r.host), "^%d+%.%d+%.%d+%.(%d+)$")
  return label .. " " .. (octet or tostring(r.host))
end

-- Result row text: "voron (Moonraker, 192.0.2.93)"; the port is shown only
-- when it is not the type's default.
function M.label(r, defaultPort)
  local where = tostring(r.host)
  if defaultPort and r.port ~= defaultPort then where = where .. ":" .. tostring(r.port) end
  return M.defaultName(r) .. " (" .. (M.LABEL[r.type] or tostring(r.type)) .. ", " .. where .. ")"
end

-- "a.b.c.d" with each part 0..255 (leading zeros dropped), not 0.0.0.0;
-- nil for anything else.
function M.parseIp(s)
  if type(s) ~= "string" then return nil end
  local a, b, c, d = string.match(trim(s), "^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
  if not a then return nil end
  local parts = { tonumber(a), tonumber(b), tonumber(c), tonumber(d) }
  local sum = 0
  for _, v in ipairs(parts) do
    if v > 255 then return nil end
    sum = sum + v
  end
  if sum == 0 then return nil end
  return table.concat(parts, ".")
end

-- TCP port 1..65535 as a number, or nil.
function M.parsePort(s)
  local str = trim(tostring(s or ""))
  if not string.match(str, "^%d+$") then return nil end
  local n = tonumber(str)
  if n < 1 or n > 65535 then return nil end
  return n
end

-- The IPv4 address in `ifconfig <iface>` output (BusyBox "inet addr:x" or
-- "inet x"), or nil.
function M.ifconfigIp(text)
  if type(text) ~= "string" then return nil end
  return string.match(text, "inet addr:(%d+%.%d+%.%d+%.%d+)")
      or string.match(text, "inet (%d+%.%d+%.%d+%.%d+)")
end

-- The credential fields a type asks for, in prompt order, or nil.
function M.credentialFields(type_)
  local f = CREDENTIALS[type_]
  if not f then return nil end
  local out = {}
  for i, k in ipairs(f) do out[i] = k end
  return out
end

local function filled(v)
  return type(v) == "string" and trim(v) ~= ""
end

-- True when the credential prompt k is not asked, given the answers so far:
-- a PrusaLink API key replaces the username and password, and a PrusaLink
-- without a username has no password.
function M.skipField(type_, k, answers)
  if type_ ~= "prusalink" then return false end
  if (k == "user" or k == "pass") and filled(answers.apikey) then return true end
  if k == "pass" and not filled(answers.user) then return true end
  return false
end

-- Device fields from the prompt answers. An empty answer clears the field
-- (false); a PrusaLink without a username keeps no password either, and one
-- with an API key keeps neither.
function M.credentials(type_, answers)
  local out = {}
  for _, k in ipairs(CREDENTIALS[type_] or {}) do
    local v = answers[k]
    out[k] = (type(v) == "string" and v ~= "") and v or false
  end
  if type_ == "prusalink" then
    if out.apikey then out.user = false end
    if not out.user then out.pass = false end
  end
  return out
end

-- Device fields from the Credentials prompts of a printer already in the
-- list. The password prompt is never prefilled, so an empty password
-- answer keeps the stored one (nil: setDeviceCredentials leaves it);
-- everything else as M.credentials (an empty username clears both).
function M.editedCredentials(type_, answers)
  local out = M.credentials(type_, answers)
  if type_ == "prusalink" and out.user and out.pass == false then out.pass = nil end
  return out
end

-- Device fields that clear every credential of the type.
function M.clearedCredentials(type_)
  local out = {}
  for _, k in ipairs(CREDENTIALS[type_] or {}) do out[k] = false end
  return out
end

local function ipKey(host)
  local a, b, c, d = string.match(tostring(host), "^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
  if not a then return math.huge end
  return ((tonumber(a) * 256 + tonumber(b)) * 256 + tonumber(c)) * 256 + tonumber(d)
end

-- Add a scan hit to the result list (kept in address order, then type).
-- Returns the new row, or nil when that printer is already listed. Rows
-- carry id and added (already in the device list).
function M.addResult(results, r, list)
  local id = devices.idFor(r.type, r.host, r.port)
  for _, x in ipairs(results) do
    if x.id == id then return nil end
  end
  local row = { id = id, type = r.type, host = r.host, port = r.port, hostname = r.hostname,
                needsKey = r.needsKey, added = devices.get(list, id) ~= nil }
  local pos = #results + 1
  for i, x in ipairs(results) do
    local kx, kr = ipKey(x.host), ipKey(row.host)
    if kr < kx or (kr == kx and row.type < x.type) then pos = i; break end
  end
  table.insert(results, pos, row)
  return row
end

-- Refresh each row's added flag against the device list.
function M.markAdded(results, list)
  for _, x in ipairs(results) do
    x.added = devices.get(list, x.id) ~= nil
  end
end

return M
