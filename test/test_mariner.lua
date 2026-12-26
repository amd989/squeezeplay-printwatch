local mar = require("applets.PrintWatch.backends.mariner")
local fx = require("test.fixtures.load")
local dev = { id = "mariner:192.0.2.59:5000", type = "mariner", host = "192.0.2.59", port = 5000, name = "resin" }

return {
  test_mariner = function(T)
    local st = mar.normalize({ ps = fx("mariner_printing") }, dev)
    T.eq(st.state, "printing"); T.near(st.progress, 0.42, 1e-6); T.eq(st.kind, "resin")
    T.eq(st.file, "bolts.ctb"); T.eq(st.jobId, "bolts.ctb"); T.eq(st.thumbs, nil)
    T.eq(mar.normalize({ ps = fx("mariner_idle") }, dev).state, "idle")
  end,
  test_mariner_states = function(T)
    local o = fx("mariner_printing")
    o.state = "STARTING_PRINT"; T.eq(mar.normalize({ ps = o }, dev).state, "printing")
    o.state = "PAUSED"; T.eq(mar.normalize({ ps = o }, dev).state, "paused")
    o.state = "WEIRD"; T.eq(mar.normalize({ ps = o }, dev).state, "unknown")
  end,
  test_mariner_partial = function(T)
    T.eq(mar.normalize({}, dev).state, "unknown")
    T.eq(mar.normalize({ ps = { err = "timeout" } }, dev).state, "unknown")
  end,
  test_mariner_requests = function(T)
    local r = mar.requests(dev, nil)
    T.eq(#r, 1); T.eq(r[1].key, "ps"); T.eq(r[1].path, "/api/print_status")
    T.eq(mar.kind, "resin"); T.eq(mar.defaultPort, 5000)
  end,
  test_mariner_probe = function(T)
    T.eq(mar.probe.port, 5000); T.eq(mar.probe.path, "/api/print_status")
    T.eq(mar.probe.match(200, { state = "IDLE" }), { hostname = nil })
    T.ok(mar.probe.match(200, { state = "IDLE" }) ~= nil)
    T.eq(mar.probe.match(200, { state = 5 }), nil)
    T.eq(mar.probe.match(500, { state = "IDLE" }), nil)
  end,
}
