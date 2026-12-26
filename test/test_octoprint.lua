local octo = require("applets.PrintWatch.backends.octoprint")
local fx = require("test.fixtures.load")
local dev = { id = "octoprint:192.0.2.60:80", type = "octoprint", host = "192.0.2.60", port = 80,
              name = "octo", apikey = "KEY123" }

return {
  test_octo_headers_for_thumbnails = function(T)
    T.eq(octo.headers(dev), { ["X-Api-Key"] = "KEY123" })
    T.eq(octo.headers({ host = "h" }), nil)
  end,
  test_octo_printing = function(T)
    local st = octo.normalize({ job = fx("octoprint_printing") }, dev)
    T.eq(st.state, "printing"); T.near(st.progress, 0.425, 1e-6); T.eq(st.left, 912)
    T.eq(st.elapsed, 276); T.eq(st.file, "whistle_v2.gcode"); T.eq(st.kind, "fdm")
    T.eq(st.jobId, "models/whistle v2.gcode@1378847754"); T.eq(st.leftEstimated, false)
    T.eq(st.thumbs, nil)
  end,
  test_octo_paused = function(T)
    local st = octo.normalize({ job = fx("octoprint_paused") }, dev)
    T.eq(st.state, "paused"); T.near(st.progress, 0.6, 1e-6); T.eq(st.left, 1200)
  end,
  test_octo_error = function(T)
    local st = octo.normalize({ job = fx("octoprint_error") }, dev)
    T.eq(st.state, "error"); T.eq(st.message, "Error: MINTEMP triggered, system stopped!")
  end,
  test_octo_operational = function(T)
    -- every value is JSON null (userdata sentinel on the device)
    local st = octo.normalize({ job = fx("octoprint_operational") }, dev)
    T.eq(st.state, "idle"); T.eq(st.progress, nil); T.eq(st.left, nil); T.eq(st.file, nil); T.eq(st.jobId, nil)
  end,
  test_octo_state_map = function(T)
    local o = fx("octoprint_printing")
    local want = { Printing = "printing", Cancelling = "printing", Pausing = "paused", Paused = "paused",
                   Operational = "idle", Banana = "unknown", Offline = "unknown", Starting = "printing", Resuming = "printing", Finishing = "printing",
                   ["Starting print from SD"] = "printing", ["Printing from SD"] = "printing",
                   ["Offline after error"] = "error", ["Offline after error: boom"] = "error",
                   Error = "error" }
    for k, v in pairs(want) do
      o.state = k
      T.eq(octo.normalize({ job = o }, dev).state, v, k)
    end
    o.state = "Offline after error"
    T.eq(octo.normalize({ job = o }, dev).message, "Offline after error")
  end,
  test_octo_partial = function(T)
    T.eq(octo.normalize({ job = { state = "Banana" } }, dev).state, "unknown")
    T.eq(octo.normalize({ job = { err = "timeout" } }, dev).state, "unknown")
    T.eq(octo.normalize({}, dev).state, "unknown")
    T.eq(octo.normalize(nil, dev).state, "unknown")
    T.eq(octo.normalize({ job = { err = "http 403" } }, dev).state, "unknown")
  end,
  test_octo_estimate_when_no_left = function(T)
    local o = fx("octoprint_printing")
    o.progress.printTimeLeft = nil; o.progress.printTime = 1000; o.progress.completion = 50
    local st = octo.normalize({ job = o }, dev)
    T.eq(st.left, 1000); T.eq(st.leftEstimated, true)
  end,
  test_octo_requests = function(T)
    local r = octo.requests(dev, nil)
    T.eq(#r, 1); T.eq(r[1].key, "job"); T.eq(r[1].path, "/api/job")
    T.eq(r[1].headers, { ["X-Api-Key"] = "KEY123" }); T.eq(r[1].auth, nil)
    local nokey = octo.requests({ id = "x", type = "octoprint", host = "h", port = 80 }, nil)
    T.eq(nokey[1].headers, nil)
    T.eq(octo.requests({ id = "x", apikey = "" }, nil)[1].headers, nil)
    T.eq(octo.kind, "fdm"); T.eq(octo.defaultPort, 80)
  end,
  test_octo_followup_file = function(T)
    local f = octo.followUp({ job = fx("octoprint_printing") }, dev, nil)
    T.eq(#f, 1); T.eq(f[1].key, "files"); T.eq(f[1].path, "/api/files/local/models/whistle%20v2.gcode")
    T.eq(f[1].headers, { ["X-Api-Key"] = "KEY123" })
    -- same file and fetched ok: not again
    T.eq(octo.followUp({ job = fx("octoprint_printing") }, dev,
         { filePath = "models/whistle v2.gcode", metaOk = true }), nil)
    -- same file but fetch had not succeeded: retry
    T.ok(octo.followUp({ job = fx("octoprint_printing") }, dev, { filePath = "models/whistle v2.gcode" }))
    -- different file: fetch
    T.ok(octo.followUp({ job = fx("octoprint_printing") }, dev, { filePath = "other.gcode", metaOk = true }))
    -- nothing loaded or job failed
    T.eq(octo.followUp({ job = fx("octoprint_operational") }, dev, nil), nil)
    T.eq(octo.followUp({ job = { err = "timeout" } }, dev, nil), nil)
  end,
  test_octo_thumbnail = function(T)
    local st = octo.normalize({ job = fx("octoprint_printing"), files = fx("octoprint_file_thumb") }, dev)
    T.eq(st.thumbs, { { url = "/plugin/prusaslicerthumbnails/thumbnail/whistle_v2.png?20130911" } })
    T.eq(st.metaOk, true); T.eq(st.filePath, "models/whistle v2.gcode")
  end,
  test_octo_thumbnail_none_still_ok = function(T)
    local f = fx("octoprint_file_thumb"); f.thumbnail = nil; f.thumbnail_src = nil
    local st = octo.normalize({ job = fx("octoprint_printing"), files = f }, dev)
    T.eq(st.thumbs, nil); T.eq(st.metaOk, true)
  end,
  test_octo_thumbnail_failed_then_retry = function(T)
    local st = octo.normalize({ job = fx("octoprint_printing"), files = { err = "timeout" } }, dev)
    T.eq(st.thumbs, nil); T.ok(not st.metaOk)
  end,
  test_octo_carry_forward = function(T)
    local prev = { filePath = "models/whistle v2.gcode", metaOk = true, thumbs = { { url = "/t.png" } } }
    local st = octo.normalize({ job = fx("octoprint_printing") }, dev, prev)
    T.eq(st.thumbs[1].url, "/t.png"); T.eq(st.metaOk, true)
    prev.filePath = "other.gcode"
    st = octo.normalize({ job = fx("octoprint_printing") }, dev, prev)
    T.eq(st.thumbs, nil); T.ok(not st.metaOk)
  end,
  test_octo_probe_rejects_moonraker = function(T)
    T.eq(octo.probe.match(200, fx("moonraker_octo_version"), {}), nil)
    T.ok(octo.probe.match(200, fx("octoprint_version_real"), {}))
  end,
  test_octo_probe_shape = function(T)
    T.eq(octo.probe.port, 80); T.eq(octo.probe.path, "/api/version")
    T.eq(#octo.probes, 2); T.eq(octo.probes[1].port, 80); T.eq(octo.probes[2].port, 5000)
    for _, p in ipairs(octo.probes) do
      T.eq(p.path, "/api/version"); T.ok(p.match(200, fx("octoprint_version_real"), {}))
    end
    T.eq(octo.probes[1], octo.probe)
  end,
  test_octo_probe_other = function(T)
    T.eq(octo.probe.match(200, { server = "1", text = "PrusaLink 0.7" }, {}), nil)
    T.eq(octo.probe.match(200, { text = "OctoPrint 1.0" }, {}), nil)
    T.eq(octo.probe.match(404, fx("octoprint_version_real"), {}), nil)
    T.eq(octo.probe.match(200, nil, {}), nil)
  end,
  test_octo_probe_403 = function(T)
    T.ok(octo.probe.match(403, nil, { ["x-api-key"] = "required" }))
    T.ok(octo.probe.match(403, { error = "Missing or invalid API key" }, {}))
    T.eq(octo.probe.match(403, nil, {}), nil)
  end,
}
