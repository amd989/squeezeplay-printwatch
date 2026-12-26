-- Thumbnails: pick one from a Status thumbs list, fetch it, scale it to the
-- hero frame and keep a few in memory.
--
-- choose and fitZoom are pure. get needs jive (Surface) and touchkit.http,
-- both required on first use so the pure parts load off the device.
local M = {}

local CACHE_MAX = 8
local RETRY_AFTER = 60   -- seconds before a failed thumbnail is fetched again

local cache = {}         -- key -> { srf = Surface|false, at = os.time() }
local order = {}         -- keys, least recently used first
local pending = {}       -- key -> list of callbacks waiting for the fetch

local function sized(e)
  return type(e.w) == "number" and type(e.h) == "number"
end

-- The largest entry with w <= maxW and h <= maxH. If every sized entry is
-- bigger, the smallest one. Entries without sizes only when no entry is
-- sized. Entries without a url are skipped.
function M.choose(list, maxW, maxH)
  if type(list) ~= "table" then return nil end
  local fit, fitArea, small, smallArea, unsized
  for _, e in ipairs(list) do
    if type(e) == "table" and type(e.url) == "string" then
      if sized(e) then
        local area = e.w * e.h
        if e.w <= maxW and e.h <= maxH then
          if not fit or area > fitArea then fit, fitArea = e, area end
        elseif not small or area < smallArea then
          small, smallArea = e, area
        end
      elseif not unsized then
        unsized = e
      end
    end
  end
  return fit or small or unsized
end

-- The hero thumbnail: chosen up to HERO_PICK px, then scaled down to the
-- 170x170 frame, so a 32x32 + 300x300 file shows the 300x300 (R22).
M.HERO_PICK = 400

function M.forHero(list)
  return M.choose(list, M.HERO_PICK, M.HERO_PICK)
end

-- Zoom factor that fits w x h inside maxW x maxH, keeping the aspect ratio.
function M.fitZoom(w, h, maxW, maxH)
  return math.min(maxW / w, maxH / h)
end

-- http.request options for a thumbnail url of dev. A relative url goes to
-- the printer; an absolute http(s) url goes to its own host and port. The
-- backend's request headers (OctoPrint X-Api-Key) and the device's Digest
-- credentials are only sent to the printer's own host.
function M.requestFor(dev, url, headers)
  local o = { host = dev.host, port = dev.port, path = url, https = false, headers = {} }
  local scheme, rest = string.match(url, "^(%a+)://(.*)$")
  if scheme then
    scheme = string.lower(scheme)
    o.https = scheme == "https"
    local hostport, path = string.match(rest, "^([^/]*)(.*)$")
    local host, port = string.match(hostport, "^(.*):(%d+)$")
    o.host = host or hostport
    o.port = tonumber(port) or (o.https and 443 or 80)
    o.path = path ~= "" and path or "/"
  end
  if o.host == dev.host then
    for k, v in pairs(headers or {}) do o.headers[k] = v end
    if dev.user and dev.pass then
      o.auth = { type = "digest", user = dev.user, pass = dev.pass }
    end
  end
  return o
end

local function touch(key)
  for i, k in ipairs(order) do
    if k == key then table.remove(order, i); break end
  end
  order[#order + 1] = key
  while #order > CACHE_MAX do
    -- no release(): a view may still be drawing the surface; GC frees it
    cache[table.remove(order, 1)] = nil
  end
end

local function store(key, srf)
  cache[key] = { srf = srf or false, at = os.time() }
  touch(key)
  local waiting = pending[key] or {}
  pending[key] = nil
  for _, cb in ipairs(waiting) do cb(srf) end
end

-- Decode PNG/JPEG bytes and scale them to fit maxW x maxH. nil on failure.
local function decode(body, maxW, maxH)
  local Surface = require("jive.ui.Surface")
  local ok, img = pcall(Surface.loadImageData, Surface, body, #body)
  if not ok or not img then return nil end
  local w, h = img:getSize()
  if not w or w <= 0 or h <= 0 then return nil end
  local z = M.fitZoom(w, h, maxW, maxH)
  if math.abs(z - 1) < 0.01 then return img end
  local scaled = img:rotozoom(0, z, 1)
  img:release()
  return scaled
end

-- Fetch entry.url from dev, scaled to fit 170x170 (or maxW x maxH), and call
-- cb(surface), or cb(nil) when the fetch or decode fails. headers are the
-- backend's request headers for dev (see requestFor). Cached by device and
-- url: a cached surface calls cb at once; a failure is retried after
-- RETRY_AFTER seconds.
function M.get(dev, entry, cb, maxW, maxH, headers)
  maxW, maxH = maxW or 170, maxH or 170
  if type(entry) ~= "table" or type(entry.url) ~= "string" then return cb(nil) end
  local key = tostring(dev.id) .. " " .. entry.url
  local c = cache[key]
  if c and (c.srf or os.time() - c.at < RETRY_AFTER) then
    touch(key)
    return cb(c.srf or nil)
  end
  if pending[key] then
    table.insert(pending[key], cb)
    return
  end
  pending[key] = { cb }

  local http = require("applets.PrintWatch.touchkit.http")
  local o = M.requestFor(dev, entry.url, headers)
  o.timeout = 10
  http.request(o, function(code, body)
    local srf
    if code == 200 and type(body) == "string" and #body > 0 then
      srf = decode(body, maxW, maxH)
    end
    store(key, srf)
  end)
end

return M
