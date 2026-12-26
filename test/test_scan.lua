local scan = require("applets.PrintWatch.touchkit_scan")

local function yes(hostname) return function() return { hostname = hostname } end end
local function no() return nil end

-- Probe list in the documented order, with controllable match functions.
local function probeList(m)
  m = m or {}
  return {
    { type = "moonraker", port = 7125, path = "/printer/info", match = m.moonraker or no },
    { type = "mariner",   port = 5000, path = "/mariner",      match = m.mariner or no },
    { type = "octoprint", port = 5000, path = "/api/version",  match = m.octo5000 or no },
    { type = "prusalink", port = 80,   path = "/api/version",  match = m.prusa or no },
    { type = "octoprint", port = 80,   path = "/api/version",  match = m.octo80 or no },
  }
end

-- Manual request queue: tests answer requests explicitly.
local function harness(hosts, probes, concurrency)
  local H = { queue = {}, log = {}, inflight = 0, maxInflight = 0, found = {}, progress = {}, doneCount = 0 }
  H.s = scan.new{
    hosts = hosts, probes = probes, concurrency = concurrency,
    request = function(host, port, path, cb)
      H.inflight = H.inflight + 1
      if H.inflight > H.maxInflight then H.maxInflight = H.inflight end
      local r = { host = host, port = port, path = path, cb = cb }
      H.queue[#H.queue + 1] = r
      H.log[#H.log + 1] = host .. ":" .. port
    end,
  }
  function H.start()
    H.s:start(function(f) H.found[#H.found + 1] = f end,
              function(d, t) H.progress[#H.progress + 1] = { d, t } end,
              function() H.doneCount = H.doneCount + 1 end)
  end
  function H.answer(i, code, body, headers)
    local r = table.remove(H.queue, i or 1)
    H.inflight = H.inflight - 1
    r.cb(code, body, headers or {})
    return r
  end
  function H.fail(i, reason)
    local r = table.remove(H.queue, i or 1)
    H.inflight = H.inflight - 1
    r.cb(nil, reason)
    return r
  end
  -- Answer everything that is outstanding with refusals until nothing is left.
  function H.drain()
    local guard = 0
    while #H.queue > 0 do
      H.fail(1, "refused")
      guard = guard + 1
      if guard > 100000 then error("drain runaway") end
    end
  end
  return H
end

local function count(list, pat)
  local n = 0
  for _, v in ipairs(list) do if v:find(pat, 1, true) then n = n + 1 end end
  return n
end

return {
  test_hosts = function(T)
    local h = scan.hosts("192.0.2.86")
    T.eq(#h, 253); T.eq(h[1], "192.0.2.1"); T.eq(h[#h], "192.0.2.254")
    for _, v in ipairs(h) do T.ok(v ~= "192.0.2.86", "selfIp excluded") end
  end,
  test_hosts_no_self_in_range = function(T)
    T.eq(#scan.hosts("10.1.2.254"), 253)
    T.eq(#scan.hosts(nil), 0)
  end,
  test_scan_finds_and_limits = function(T)
    local hosts = scan.hosts("192.0.2.86")
    local H = harness(hosts, probeList{ moonraker = function(code, body)
      if code == 200 and body and body.result then return { hostname = body.result.hostname } end
    end }, 12)
    H.start()
    T.eq(#H.queue, 12)
    local guard = 0
    while #H.queue > 0 do
      T.ok(H.maxInflight <= 12, "in-flight cap")
      -- find the request for the moonraker device, answer it; refuse everything else
      local idx
      for i, r in ipairs(H.queue) do
        if r.host == "192.0.2.93" and r.port == 7125 then idx = i end
      end
      if idx then H.answer(idx, 200, { result = { hostname = "voron" } }) else H.fail(1, "refused") end
      guard = guard + 1
      if guard > 5000 then error("runaway") end
    end
    T.ok(H.maxInflight <= 12)
    T.eq(#H.found, 1)
    T.eq(H.found[1], { type = "moonraker", host = "192.0.2.93", port = 7125, hostname = "voron" })
    T.eq(H.doneCount, 1)
    T.eq(H.progress[#H.progress], { 253, 253 })
    T.eq(#H.progress, 253)
  end,
  test_probe_order = function(T)
    local H = harness({ "1.1.1.1" }, probeList(), 12)
    H.start()
    T.eq(#H.queue, 1)
    H.fail(1, "refused"); H.fail(1, "refused"); H.fail(1, "refused"); H.fail(1, "refused"); H.fail(1, "refused")
    T.eq(H.log, { "1.1.1.1:7125", "1.1.1.1:5000", "1.1.1.1:5000", "1.1.1.1:80", "1.1.1.1:80" })
    T.eq(H.s.done, true); T.eq(H.doneCount, 1)
    T.eq(H.progress, { { 1, 1 } })
  end,
  test_one_probe_at_a_time_per_host = function(T)
    local H = harness({ "1.1.1.1" }, probeList(), 12)
    H.start()
    T.eq(#H.queue, 1)
    H.fail(1, "refused")
    T.eq(#H.queue, 1)
  end,
  test_timeout_first_probe_finishes_host = function(T)
    local H = harness({ "1.1.1.1", "1.1.1.2" }, probeList(), 12)
    H.start()
    H.fail(1, "timeout")       -- 1.1.1.1 dead: finished after one request
    T.eq(count(H.log, "1.1.1.1:"), 1)
    T.eq(H.progress, { { 1, 2 } })
    H.drain()
    T.eq(count(H.log, "1.1.1.1:"), 1)
    T.eq(count(H.log, "1.1.1.2:"), 5)
    T.eq(H.doneCount, 1)
  end,
  test_timeout_later_probe_continues = function(T)
    local H = harness({ "1.1.1.1" }, probeList(), 12)
    H.start()
    H.fail(1, "refused")       -- first probe refused
    H.fail(1, "timeout")       -- second probe times out: not the first, keep going
    H.drain()
    T.eq(#H.log, 5)
  end,
  test_refused_moves_on = function(T)
    local H = harness({ "1.1.1.1" }, probeList{ prusa = yes("prusa1") }, 12)
    H.start()
    H.fail(1, "refused")
    T.eq(#H.queue, 1); T.eq(H.queue[1].port, 5000)
    H.fail(1, "refused"); H.fail(1, "refused")
    H.answer(1, 200, {})
    H.drain()
    T.eq(#H.found, 1); T.eq(H.found[1].type, "prusalink"); T.eq(H.found[1].hostname, "prusa1")
  end,
  test_octoprint_same_type_skip = function(T)
    local H = harness({ "1.1.1.1" }, probeList{ octo5000 = yes("octo"), prusa = yes("prusa") }, 12)
    H.start()
    H.answer(1, 404, nil)                                  -- moonraker: no match
    H.answer(1, 404, nil)                                  -- mariner: no match
    H.answer(1, 200, { version = "1" })                    -- octoprint 5000: match
    T.eq(#H.found, 1); T.eq(H.found[1].type, "octoprint"); T.eq(H.found[1].port, 5000)
    T.eq(H.queue[1].port, 80)                              -- prusalink 80 still runs
    H.answer(1, 200, {})                                   -- prusalink match
    T.eq(#H.found, 2); T.eq(H.found[2].type, "prusalink")
    T.eq(#H.queue, 0)                                      -- octoprint 80 skipped
    T.eq(count(H.log, "1.1.1.1:80"), 1)
    T.eq(H.doneCount, 1)
    T.eq(H.progress, { { 1, 1 } })
  end,
  test_match_error_is_no_match = function(T)
    local H = harness({ "1.1.1.1" }, probeList{
      moonraker = function() error("boom") end,
      mariner = yes("m"),
    }, 12)
    H.start()
    H.answer(1, 200, {})
    H.answer(1, 200, {})
    T.eq(#H.found, 1); T.eq(H.found[1].type, "mariner")
    H.drain()
    T.eq(H.doneCount, 1)
  end,
  test_cancel = function(T)
    local hosts = {}
    for i = 1, 40 do hosts[i] = "10.0.0." .. i end
    local H = harness(hosts, probeList{ moonraker = yes("x") }, 12)
    H.start()
    T.eq(#H.queue, 12)
    local pending = H.queue
    H.queue = {}
    local before = #H.log
    H.s:cancel()
    T.eq(H.doneCount, 1)
    -- late callbacks are ignored: no found, no progress, no new requests
    for _, r in ipairs(pending) do r.cb(200, {}, {}) end
    T.eq(#H.log, before); T.eq(#H.found, 0); T.eq(#H.progress, 0)
    T.eq(H.doneCount, 1)
  end,
  test_cancel_idempotent = function(T)
    local H = harness({ "1.1.1.1" }, probeList(), 12)
    H.start()
    H.s:cancel(); H.s:cancel()
    T.eq(H.doneCount, 1)
  end,
  test_cancel_after_done = function(T)
    local H = harness({ "1.1.1.1" }, probeList(), 12)
    H.start()
    H.drain()
    T.eq(H.doneCount, 1)
    H.s:cancel()
    T.eq(H.doneCount, 1)
  end,
  test_inflight_cap_many_hosts = function(T)
    local hosts = {}
    for i = 1, 100 do hosts[i] = "10.0.1." .. i end
    local H = harness(hosts, probeList(), 5)
    H.start()
    T.eq(#H.queue, 5)
    H.drain()
    T.eq(H.maxInflight, 5)
    T.eq(H.doneCount, 1)
    T.eq(H.progress[#H.progress], { 100, 100 })
  end,
  test_synchronous_request = function(T)
    -- request that answers inline must not recurse unboundedly or break counts
    local found, done, last = 0, 0, nil
    local s = scan.new{
      hosts = { "1.1.1.1", "1.1.1.2", "1.1.1.3" }, probes = probeList{ moonraker = yes("h") },
      concurrency = 2,
      request = function(host, port, path, cb) cb(200, {}, {}) end,
    }
    s:start(function() found = found + 1 end, function(d, t) last = { d, t } end,
            function() done = done + 1 end)
    T.eq(found, 3); T.eq(done, 1); T.eq(last, { 3, 3 })
  end,
  test_no_hosts = function(T)
    local H = harness({}, probeList(), 12)
    H.start()
    T.eq(H.doneCount, 1)
  end,
}
