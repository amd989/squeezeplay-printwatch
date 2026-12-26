-- HTTP Digest authentication (RFC 2617) for PrusaLink. Pure module.
local md5 = require("md5")

local M = {}

local function hex(s)
  local ctx = md5.new()
  ctx:update(s)
  return ctx:digest()
end

-- Parse a WWW-Authenticate header. Returns nil unless it is a Digest challenge.
function M.parseChallenge(header)
  if type(header) ~= "string" then return nil end
  local rest = header:match("^%s*[Dd][Ii][Gg][Ee][Ss][Tt]%s+(.*)$")
  if not rest then return nil end
  local ch = {}
  for k, v in rest:gmatch('([%w_%-]+)%s*=%s*"([^"]*)"') do ch[k:lower()] = v end
  for k, v in rest:gmatch('([%w_%-]+)%s*=%s*([^%s,"]+)') do
    if ch[k:lower()] == nil then ch[k:lower()] = v end
  end
  return ch
end

local function hasAuthQop(qop)
  if not qop then return false end
  for tok in qop:gmatch("[^,%s]+") do
    if tok == "auth" then return true end
  end
  return false
end

-- Build the Authorization header value. nc is an integer.
function M.authorization(ch, user, pass, method, uri, cnonce, nc)
  local ha1 = hex(user .. ":" .. ch.realm .. ":" .. pass)
  local ha2 = hex(method .. ":" .. uri)
  local parts = {
    'username="' .. user .. '"',
    'realm="' .. ch.realm .. '"',
    'nonce="' .. ch.nonce .. '"',
    'uri="' .. uri .. '"',
  }
  local response
  if hasAuthQop(ch.qop) then
    local ncs = string.format("%08x", nc)
    response = hex(ha1 .. ":" .. ch.nonce .. ":" .. ncs .. ":" .. cnonce .. ":auth:" .. ha2)
    parts[#parts + 1] = 'response="' .. response .. '"'
    parts[#parts + 1] = "qop=auth"
    parts[#parts + 1] = "nc=" .. ncs
    parts[#parts + 1] = 'cnonce="' .. cnonce .. '"'
  else
    response = hex(ha1 .. ":" .. ch.nonce .. ":" .. ha2)
    parts[#parts + 1] = 'response="' .. response .. '"'
  end
  if ch.opaque then parts[#parts + 1] = 'opaque="' .. ch.opaque .. '"' end
  if ch.algorithm then parts[#parts + 1] = "algorithm=" .. ch.algorithm end
  return "Digest " .. table.concat(parts, ", ")
end

return M
