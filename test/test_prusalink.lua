local prusa = require("applets.PrintWatch.backends.prusalink")
local fx = require("test.fixtures.load")
local dev = { id = "prusalink:192.0.2.94:80", type = "prusalink", host = "192.0.2.94", port = 80,
              name = "mk4", user = "maker", pass = "x" }

return {
  test_prusalink_printing = function(T)
    local st = prusa.normalize({ status = fx("prusalink_printing"), job = fx("prusalink_job_printing") }, dev)
    T.eq(st.state, "printing"); T.near(st.progress, 0.42, 1e-6); T.eq(st.left, 520)
    T.eq(st.elapsed, 526); T.eq(st.jobId, "420"); T.eq(st.kind, "fdm"); T.eq(st.leftEstimated, false)
    T.eq(st.file, "Spice Harvester_0.3mm_PLA_MK3S_12m.gcode")
    T.eq(st.thumbs, { { url = "/api/thumbnails/local/Spice%20Harvester_0.3mm_PLA_MK3S_12m.gcode.orig.png" } })
  end,
  test_prusalink_printing_without_job = function(T)
    -- status alone still carries progress and times
    local st = prusa.normalize({ status = fx("prusalink_printing") }, dev)
    T.eq(st.state, "printing"); T.near(st.progress, 0.42, 1e-6); T.eq(st.left, 520); T.eq(st.jobId, "420")
    T.eq(st.file, nil); T.eq(st.thumbs, nil)
  end,
  test_prusalink_job_204 = function(T)
    -- 204 No Content may arrive as an empty table or an error: same as no job
    local st = prusa.normalize({ status = fx("prusalink_printing"), job = {} }, dev)
    T.eq(st.state, "printing"); T.eq(st.file, nil)
    st = prusa.normalize({ status = fx("prusalink_printing"), job = { err = "http 204" } }, dev)
    T.eq(st.state, "printing"); T.eq(st.left, 520)
  end,
  test_prusalink_file_fallback = function(T)
    local job = fx("prusalink_job_printing")
    job.file.display_name = nil
    T.eq(prusa.normalize({ status = fx("prusalink_printing"), job = job }, dev).file, "SPICE~1.GCO")
  end,
  test_prusalink_attention = function(T)
    local st = prusa.normalize({ status = fx("prusalink_attention") }, dev)
    T.eq(st.state, "attention"); T.eq(st.message, "Needs attention"); T.near(st.progress, 0.61, 1e-6)
  end,
  test_prusalink_finished = function(T)
    local st = prusa.normalize({ status = fx("prusalink_finished") }, dev)
    T.eq(st.state, "complete"); T.eq(st.progress, nil)
  end,
  test_prusalink_finished_carry = function(T)
    local prev = { state = "printing", jobId = "420", file = "kept.gcode", progress = 0.97,
                   thumbs = { { url = "/t.png" } } }
    local st = prusa.normalize({ status = fx("prusalink_finished"), job = {} }, dev, prev)
    T.eq(st.state, "complete"); T.eq(st.jobId, "420"); T.eq(st.file, "kept.gcode")
    T.eq(st.thumbs[1].url, "/t.png"); T.near(st.progress, 0.97, 1e-6)
    local o = fx("prusalink_finished"); o.printer.state = "STOPPED"
    T.eq(prusa.normalize({ status = o }, dev, prev).jobId, "420")
    st = prusa.normalize({ status = fx("prusalink_finished") }, dev)
    T.eq(st.state, "complete"); T.eq(st.jobId, nil); T.eq(st.file, nil); T.eq(st.thumbs, nil)
  end,
  test_prusalink_idle = function(T)
    T.eq(prusa.normalize({ status = fx("prusalink_idle") }, dev).state, "idle")
  end,
  test_prusalink_state_map = function(T)
    local o = fx("prusalink_idle")
    local want = { PRINTING = "printing", PAUSED = "paused", ATTENTION = "attention", FINISHED = "complete",
                   STOPPED = "cancelled", ERROR = "error", IDLE = "idle", READY = "idle", BUSY = "idle",
                   WEIRD = "unknown" }
    for k, v in pairs(want) do
      o.printer.state = k
      T.eq(prusa.normalize({ status = o }, dev).state, v, k)
    end
  end,
  test_prusalink_partial = function(T)
    T.eq(prusa.normalize({ status = { err = "timeout" } }, dev).state, "unknown")
    T.eq(prusa.normalize({}, dev).state, "unknown")
    T.eq(prusa.normalize(nil, dev).state, "unknown")
    T.eq(prusa.normalize({ status = {} }, dev).state, "unknown")
  end,
  test_prusalink_null_tolerant = function(T)
    -- JSON null decodes to a userdata sentinel on the device
    local sentinel = fx("octoprint_operational").job.estimatedPrintTime
    local o = fx("prusalink_printing")
    o.job.progress = sentinel; o.job.time_remaining = sentinel; o.job.id = sentinel
    local st = prusa.normalize({ status = o, job = sentinel }, dev)
    T.eq(st.state, "printing"); T.eq(st.progress, nil); T.eq(st.jobId, nil)
    o.printer = sentinel
    T.eq(prusa.normalize({ status = o }, dev).state, "unknown")
  end,
  test_prusalink_requests = function(T)
    local r = prusa.requests(dev, nil)
    T.eq(#r, 1); T.eq(r[1].key, "status"); T.eq(r[1].path, "/api/v1/status"); T.eq(r[1].auth, "digest")
    T.eq(prusa.kind, "fdm"); T.eq(prusa.defaultPort, 80)
  end,
  test_prusalink_followup = function(T)
    -- job requested when the status carries a job
    local f = prusa.followUp({ status = fx("prusalink_printing") }, dev, nil)
    T.eq(#f, 1); T.eq(f[1].key, "job"); T.eq(f[1].path, "/api/v1/job"); T.eq(f[1].auth, "digest")
    -- ... or while prev was active (job may be about to end), not otherwise
    T.ok(prusa.followUp({ status = fx("prusalink_finished") }, dev, { state = "printing" }))
    T.eq(prusa.followUp({ status = fx("prusalink_idle") }, dev, { state = "idle" }), nil)
    T.eq(prusa.followUp({ status = fx("prusalink_idle") }, dev, nil), nil)
    T.eq(prusa.followUp({ status = { err = "timeout" } }, dev, nil), nil)
  end,
  -- PrusaLink can use an API key (X-Api-Key) instead of a Digest login
  test_prusalink_api_key = function(T)
    local kdev = { id = "prusalink:192.0.2.94:80", type = "prusalink", host = "192.0.2.94",
                   port = 80, name = "mk4", apikey = "KEY9" }
    T.eq(prusa.headers(kdev), { ["X-Api-Key"] = "KEY9" })
    T.eq(prusa.headers(dev), nil)
    T.eq(prusa.headers({ apikey = "" }), nil)
    local r = prusa.requests(kdev, nil)
    T.eq(r[1].headers, { ["X-Api-Key"] = "KEY9" })
    local f = prusa.followUp({ status = fx("prusalink_printing") }, kdev, nil)
    T.eq(f[1].headers, { ["X-Api-Key"] = "KEY9" })
    -- a Digest login sends no key header
    T.eq(prusa.requests(dev, nil)[1].headers, nil)
  end,
  test_prusalink_carry_forward = function(T)
    local prev = { jobId = "420", file = "kept.gcode", thumbs = { { url = "/t.png" } } }
    local st = prusa.normalize({ status = fx("prusalink_printing") }, dev, prev)
    T.eq(st.file, "kept.gcode"); T.eq(st.thumbs[1].url, "/t.png")
    prev.jobId = "7"
    T.eq(prusa.normalize({ status = fx("prusalink_printing") }, dev, prev).file, nil)
  end,
  test_prusalink_probe = function(T)
    T.eq(prusa.probe.port, 80); T.eq(prusa.probe.path, "/api/v1/info")
    T.ok(prusa.probe.match(401, nil, { ["www-authenticate"] = 'Digest realm="Printer API", nonce="1"' }))
    T.eq(prusa.probe.match(401, nil, { ["www-authenticate"] = 'Basic realm="other"' }), nil)
    T.eq(prusa.probe.match(401, nil, {}), nil)
    T.eq(prusa.probe.match(200, { serial = "CZPX4720X004XC34242", hostname = "prusa-mk3.lan" }, {}),
         { hostname = "prusa-mk3.lan" })
    T.ok(prusa.probe.match(200, { serial = "CZPX4720X004XC34242" }, {}))
    T.eq(prusa.probe.match(200, { foo = 1 }, {}), nil)
    T.eq(prusa.probe.match(404, nil, {}), nil)
  end,
}
