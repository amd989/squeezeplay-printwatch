-- touchkit.http against fake jive classes: a socket that records fetches and a
-- timer that fires on demand.
local http = require("applets.PrintWatch.touchkit_http")

local function fakes()
  local f = { sockets = {}, fetched = {}, timers = {} }
  local function Socket(jnt, host, port, name)
    local s = { host = host, port = port, closed = 0 }
    function s.fetch(self, req) f.fetched[#f.fetched + 1] = req end
    function s.close(self, err)
      self.closed = self.closed + 1
      for _, r in ipairs(f.fetched) do
        if not r.answered then r.answered = true; r.sink(nil, err) end
      end
    end
    f.sockets[#f.sockets + 1] = s
    return s
  end
  local function RequestHttp(sink, method, path, options)
    local r = { sink = sink, method = method, path = path, options = options, status = false }
    function r.t_getResponseStatus(self) return self.status end
    return r
  end
  local function Timer(ms, fn, once)
    local t = { ms = ms, fn = fn, running = false }
    function t.start(self) self.running = true end
    function t.stop(self) self.running = false end
    f.timers[#f.timers + 1] = t
    return t
  end
  http._setDeps({ SocketHttp = Socket, RequestHttp = RequestHttp, Timer = Timer, jnt = {} })
  return f
end

-- Answer a fetched request the way RequestHttp does.
local function reply(req, code, headers, body)
  req.answered = true
  req.status = code
  req.options.headersSink(headers or {})
  if code == 200 then
    if body and body ~= "" then req.sink(body); req.sink(nil) end
  else
    req.sink(nil, "HTTP/1.1 " .. code .. " Status")
  end
end

local function recorder()
  local calls = {}
  return calls, function(code, body, headers, err)
    calls[#calls + 1] = { code = code, body = body, headers = headers, err = err }
  end
end

local CHALLENGE = 'Digest realm="Printer API", nonce="abc123", qop="auth"'

return {
  test_http_200_and_socket_reuse = function(T)
    local f = fakes()
    local calls, cb = recorder()
    http.request({ host = "10.0.0.1", port = 7125, path = "/printer/info" }, cb)
    T.eq(f.fetched[1].path, "/printer/info")
    T.eq(f.fetched[1].method, "GET")
    reply(f.fetched[1], 200, { ["Content-Type"] = "application/json" }, '{"a":1}')
    T.eq(calls[1].code, 200)
    T.eq(calls[1].body, '{"a":1}')
    T.eq(calls[1].headers["content-type"], "application/json")
    T.eq(calls[1].err, nil)
    T.eq(f.timers[1].running, false, "timer stopped")
    http.request({ host = "10.0.0.1", port = 7125, path = "/x" }, cb)
    T.eq(#f.sockets, 1, "one socket per host:port")
    http.request({ host = "10.0.0.1", port = 80, path = "/x" }, cb)
    T.eq(#f.sockets, 2)
  end,

  test_http_non200_code_parsed = function(T)
    local f = fakes()
    local calls, cb = recorder()
    http.request({ host = "h", port = 1, path = "/nope" }, cb)
    reply(f.fetched[1], 404)
    T.eq(calls[1].code, 404)
    T.eq(calls[1].body, nil)
    T.eq(calls[1].err, "HTTP/1.1 404 Status")
  end,

  test_http_empty_200 = function(T)
    local f = fakes()
    local calls, cb = recorder()
    http.request({ host = "h", port = 1, path = "/" }, cb)
    reply(f.fetched[1], 200, { ["Content-Length"] = "0" }, "")
    T.eq(calls[1].code, 200)
    T.eq(calls[1].body, "")
  end,

  test_http_timeout_closes_socket = function(T)
    local f = fakes()
    local calls, cb = recorder()
    http.request({ host = "h", port = 1, path = "/", timeout = 2 }, cb)
    T.eq(f.timers[1].ms, 2000)
    f.timers[1].fn()
    T.eq(#calls, 1)
    T.eq(calls[1].code, nil)
    T.eq(calls[1].err, "timeout")
    T.eq(f.sockets[1].closed, 1)
  end,

  test_http_transport_error = function(T)
    local f = fakes()
    local calls, cb = recorder()
    http.request({ host = "h", port = 1, path = "/" }, cb)
    f.fetched[1].sink(nil, "connection refused")
    T.eq(calls[1].code, nil)
    T.eq(calls[1].err, "connection refused")
  end,

  test_http_one_request_at_a_time_per_host = function(T)
    local f = fakes()
    local calls, cb = recorder()
    http.request({ host = "h", port = 1, path = "/a" }, cb)
    http.request({ host = "h", port = 1, path = "/b" }, cb)
    T.eq(#f.fetched, 1)
    reply(f.fetched[1], 200, {}, "A")
    T.eq(#f.fetched, 2)
    T.eq(f.fetched[2].path, "/b")
    reply(f.fetched[2], 200, {}, "B")
    T.eq(calls[2].body, "B")
  end,

  test_http_digest_retry_then_preemptive = function(T)
    local f = fakes()
    local calls, cb = recorder()
    local auth = { type = "digest", user = "maker", pass = "secret" }
    http.request({ host = "p", port = 80, path = "/api/v1/status", auth = auth,
                   headers = { ["X-Test"] = "1" } }, cb)
    T.eq(f.fetched[1].options.headers["Authorization"], nil)
    reply(f.fetched[1], 401, { ["WWW-Authenticate"] = CHALLENGE })
    T.eq(#calls, 0, "401 retried, not reported")
    local h2 = f.fetched[2].options.headers
    T.ok(h2["Authorization"]:find('^Digest username="maker"'), "digest header")
    T.ok(h2["Authorization"]:find("nc=00000001", 1, true), "nc 1")
    T.ok(h2["Authorization"]:find('uri="/api/v1/status"', 1, true), "uri")
    T.eq(h2["X-Test"], "1", "caller headers kept")
    reply(f.fetched[2], 200, {}, "{}")
    T.eq(calls[1].code, 200)
    http.request({ host = "p", port = 80, path = "/api/v1/job", auth = auth }, cb)
    local h3 = f.fetched[3].options.headers["Authorization"]
    T.ok(h3 and h3:find("nc=00000002", 1, true), "pre-emptive with next nc")
  end,

  test_http_digest_retry_only_once = function(T)
    local f = fakes()
    local calls, cb = recorder()
    local auth = { type = "digest", user = "maker", pass = "wrong" }
    http.request({ host = "p", port = 80, path = "/s", auth = auth }, cb)
    reply(f.fetched[1], 401, { ["WWW-Authenticate"] = CHALLENGE })
    reply(f.fetched[2], 401, { ["WWW-Authenticate"] = CHALLENGE })
    T.eq(#f.fetched, 2)
    T.eq(calls[1].code, 401)
  end,

  test_http_no_credentials_no_retry = function(T)
    local f = fakes()
    local calls, cb = recorder()
    http.request({ host = "p", port = 80, path = "/s", auth = { type = "digest" } }, cb)
    reply(f.fetched[1], 401, { ["WWW-Authenticate"] = CHALLENGE })
    T.eq(#f.fetched, 1)
    T.eq(calls[1].code, 401)
    T.eq(calls[1].headers["www-authenticate"], CHALLENGE)
  end,

  -- close=true (the network scan): the socket is closed and forgotten after
  -- the reply, on a timer (not inside the socket's own callback)
  test_http_close_option_drops_socket = function(T)
    local f = fakes()
    local calls, cb = recorder()
    http.request({ host = "s", port = 80, path = "/a", timeout = 1.5, close = true }, cb)
    T.eq(f.timers[1].ms, 1500)
    reply(f.fetched[1], 404)
    T.eq(calls[1].code, 404)
    T.eq(f.sockets[1].closed, 0, "not closed inside the callback")
    local closer = f.timers[2]
    T.ok(closer and closer.running and closer.ms == 0, "close timer started")
    closer.fn()
    T.eq(f.sockets[1].closed, 1)
    http.request({ host = "s", port = 80, path = "/b" }, cb)
    T.eq(#f.sockets, 2, "a new socket after the close")
  end,

  test_http_close_option_skipped_while_busy = function(T)
    local f = fakes()
    local calls, cb = recorder()
    http.request({ host = "s", port = 80, path = "/a", close = true }, cb)
    reply(f.fetched[1], 200, {}, "{}")
    -- another request for the same host:port before the close timer fires
    http.request({ host = "s", port = 80, path = "/b" }, cb)
    f.timers[2].fn()
    T.eq(f.sockets[1].closed, 0, "kept for the request in flight")
    T.eq(f.fetched[2].path, "/b")
    reply(f.fetched[2], 200, {}, "{}")
    T.eq(#calls, 2)
    http.request({ host = "s", port = 80, path = "/c" }, cb)
    T.eq(#f.sockets, 1, "still the same socket")
  end,

  test_http_no_close_by_default = function(T)
    local f = fakes()
    local calls, cb = recorder()
    http.request({ host = "s", port = 80, path = "/a" }, cb)
    reply(f.fetched[1], 200, {}, "{}")
    T.eq(#f.timers, 1, "only the request timeout timer")
    T.eq(f.sockets[1].closed, 0)
  end,
}
