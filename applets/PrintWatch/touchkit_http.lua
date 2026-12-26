-- Non-blocking HTTP GET for jive applets, on jive.net.SocketHttp (or
-- SocketHttps) and the jnt network loop.
--
-- http.request({ host=, port=, path=, https=false, headers={},
--                auth=nil|{type="digest", user=, pass=}, timeout=5,
--                close=false }, cb)
-- close=true closes and forgets the host:port socket once it is idle (one-off
-- requests such as the network scan, so ~760 probe sockets do not stay).
-- cb(code, body, headersLowercase, err): code is a number, or nil when the
-- request never got an HTTP status (timeout, refused, ...). body is the raw
-- string for a 200, nil otherwise. err is nil for a 200, else the status line
-- ("HTTP/1.1 404 Not Found") or the transport error.
--
-- One socket per host:port, reused (keep-alive). Requests to the same
-- host:port run one at a time, so a slow host never pipelines.
-- A 401 with a Digest challenge is retried once; the challenge is kept per
-- host:port and sent pre-emptively next time with an incrementing nc.
local digest = require("applets.PrintWatch.touchkit_digest")

local M = {}

local deps            -- jive classes; tests swap them with M._setDeps
local conns = {}      -- "host:port" -> { key, sock, queue, busy }
local challenges = {} -- "host:port" -> { ch = parsed challenge, nc = last nc }

local function jive()
  if not deps then
    deps = {
      SocketHttp = require("jive.net.SocketHttp"),
      RequestHttp = require("jive.net.RequestHttp"),
      Timer = require("jive.ui.Timer"),
      jnt = jnt,
    }
  end
  return deps
end

-- Test hook: replace the jive classes and forget sockets and challenges.
function M._setDeps(d)
  deps = d
  conns = {}
  challenges = {}
end

local function connFor(o)
  local key = o.host .. ":" .. tostring(o.port)
  local c = conns[key]
  if not c then
    local d = jive()
    local class = d.SocketHttp
    if o.https then class = d.SocketHttps or require("jive.net.SocketHttps") end
    c = { key = key, sock = class(d.jnt, o.host, o.port, "touchkit " .. key), queue = {}, busy = false }
    conns[key] = c
  end
  return c
end

local function cnonce()
  return string.format("%04x%04x%04x%04x", math.random(0, 65535), math.random(0, 65535),
    math.random(0, 65535), math.random(0, 65535))
end

-- One HTTP exchange on the connection. done(code, body, headers, err) once.
local function exchange(c, o, headers, done)
  local d = jive()
  local finished, timer, req = false, nil, nil
  local chunks, respHeaders = {}, {}

  local function finish(code, body, err)
    if finished then return end
    finished = true
    if timer then timer:stop() end
    done(code, body, respHeaders, err)
  end

  req = d.RequestHttp(function(chunk, err)
    if finished then return end
    if err then
      -- non-200 replies arrive here as the status line
      local code = tonumber(string.match(tostring(err), "^HTTP/%d+%.%d+%s+(%d%d%d)"))
      finish(code, nil, tostring(err))
    elseif chunk then
      chunks[#chunks + 1] = chunk
    else
      finish(200, table.concat(chunks), nil)
    end
  end, "GET", o.path, {
    headers = headers,
    headersSink = function(h)
      for k, v in pairs(h) do respHeaders[string.lower(k)] = v end
      -- RequestHttp never calls the body sink for a 200 with an empty body
      if req and req:t_getResponseStatus() == 200 and respHeaders["content-length"] == "0" then
        finish(200, "", nil)
      end
    end,
  })

  timer = d.Timer(math.floor((o.timeout or 5) * 1000), function()
    if finished then return end
    -- drop the stuck connection; the next request reconnects
    c.sock:close("timeout")
    finish(nil, nil, "timeout")
  end, true)
  timer:start()

  local ok, e = pcall(c.sock.fetch, c.sock, req)
  if not ok then finish(nil, nil, tostring(e)) end
end

local function digestAuth(o)
  local a = o.auth
  if type(a) == "table" and a.type == "digest"
      and type(a.user) == "string" and type(a.pass) == "string" then
    return a
  end
  return nil
end

-- The whole request, including the Digest retry. release() frees the
-- connection for the next queued request.
local function run(c, job, release)
  local o, cb = job.o, job.cb
  local auth = digestAuth(o)
  local retried = false

  local function attempt()
    local headers = {}
    for k, v in pairs(o.headers or {}) do headers[k] = v end
    local cached = auth and challenges[c.key]
    if cached then
      cached.nc = cached.nc + 1
      headers["Authorization"] = digest.authorization(cached.ch, auth.user, auth.pass,
        "GET", o.path, cnonce(), cached.nc)
    end
    exchange(c, o, headers, function(code, body, h, err)
      if code == 401 and auth and not retried then
        local ch = digest.parseChallenge(h["www-authenticate"])
        if ch and ch.realm and ch.nonce then
          retried = true
          challenges[c.key] = { ch = ch, nc = 0 }
          return attempt()
        end
      end
      release()
      cb(code, body, h, err)
    end)
  end

  attempt()
end

-- close = true: drop the socket once the connection is idle. Done on a
-- timer, outside the socket's own callback (SocketHttp still works on its
-- state after the response sink returns), and skipped when another request
-- has come in for the same host:port meanwhile.
local function closeWhenIdle(c)
  local t = jive().Timer(0, function()
    if conns[c.key] == c and not c.busy and #c.queue == 0 then
      conns[c.key] = nil
      c.sock:close("done")
    end
  end, true)
  t:start()
end

local function pump(c)
  if c.busy then return end
  local job = table.remove(c.queue, 1)
  if not job then return end
  c.busy = true
  run(c, job, function()
    c.busy = false
    if job.o.close and #c.queue == 0 then closeWhenIdle(c) end
    pump(c)
  end)
end

function M.request(o, cb)
  local c = connFor(o)
  c.queue[#c.queue + 1] = { o = o, cb = cb }
  pump(c)
end

return M
