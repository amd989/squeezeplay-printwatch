local moon = require("applets.PrintWatch.backends.moonraker")
local fx = require("test.fixtures.load")
local dev = { id = "moonraker:192.0.2.93:7125", type = "moonraker", host = "192.0.2.93", port = 7125, name = "voron" }

return {
  test_moonraker_printing = function(T)
    local st = moon.normalize({ objects = fx("moonraker_printing"), history = fx("moonraker_history"),
                                meta = fx("moonraker_meta_benchy") }, dev)
    T.eq(st.state, "printing"); T.near(st.progress, 0.42, 1e-6); T.eq(st.left, 7420 - 3100)
    T.eq(st.leftEstimated, false); T.eq(st.thumbs[2].w, 300); T.eq(st.file, "benchy_0.2mm_PLA.gcode")
    T.eq(st.jobId, "00000B"); T.eq(st.kind, "fdm"); T.eq(st.elapsed, 3100)
    T.eq(st.thumbs[2].url, "/server/files/gcodes/.thumbs/benchy_0.2mm_PLA-300x300.png")
  end,
  test_moonraker_thumb_subdir = function(T)
    local objs = fx("moonraker_printing")
    objs.result.status.print_stats.filename = "sub/dir/benchy.gcode"
    local st = moon.normalize({ objects = objs, meta = fx("moonraker_meta_benchy") }, dev)
    T.eq(st.thumbs[1].url, "/server/files/gcodes/sub/dir/.thumbs/benchy_0.2mm_PLA-32x32.png")
  end,
  test_moonraker_carry_forward = function(T)
    local prev = { file = "benchy_0.2mm_PLA.gcode", estimated = 7420, thumbs = { { w = 1, h = 1, url = "x" } } }
    local st = moon.normalize({ objects = fx("moonraker_printing") }, dev, prev)
    T.eq(st.left, 7420 - 3100); T.eq(st.thumbs[1].url, "x")
  end,
  test_moonraker_idle = function(T)
    local st = moon.normalize({ objects = fx("moonraker_idle") }, dev)
    T.eq(st.state, "idle"); T.eq(st.file, nil)
  end,
  test_moonraker_complete = function(T)
    T.eq(moon.normalize({ objects = fx("moonraker_complete") }, dev).state, "complete")
  end,
  test_moonraker_klippy_error = function(T)
    local st = moon.normalize({ objects = fx("moonraker_klippy_error") }, dev)
    T.eq(st.state, "error"); T.ok(st.message:find("Unable to connect", 1, true))
  end,
  test_moonraker_startup = function(T)
    local o = fx("moonraker_idle"); o.result.status.webhooks.state = "startup"
    T.eq(moon.normalize({ objects = o }, dev).state, "unknown")
    o.result.status.webhooks.state = "shutdown"; o.result.status.webhooks.state_message = "boom"
    local st = moon.normalize({ objects = o }, dev)
    T.eq(st.state, "error"); T.eq(st.message, "boom")
  end,
  test_moonraker_runout = function(T)
    local st = moon.normalize({ objects = fx("moonraker_paused_runout") }, dev)
    T.eq(st.state, "attention")
  end,
  test_moonraker_paused_plain = function(T)
    local o = fx("moonraker_paused_runout")
    o.result.status["filament_switch_sensor runout"].filament_detected = true
    T.eq(moon.normalize({ objects = o }, dev).state, "paused")
    o.result.status.display_status.message = "Change filament"
    local st = moon.normalize({ objects = o }, dev)
    T.eq(st.state, "attention"); T.eq(st.message, "Change filament")
  end,
  test_moonraker_cancelled_and_error = function(T)
    local o = fx("moonraker_printing")
    o.result.status.print_stats.state = "cancelled"
    T.eq(moon.normalize({ objects = o }, dev).state, "cancelled")
    o.result.status.print_stats.state = "error"; o.result.status.print_stats.message = "Heater fail"
    local st = moon.normalize({ objects = o }, dev)
    T.eq(st.state, "error"); T.eq(st.message, "Heater fail")
  end,
  test_moonraker_partial = function(T)
    T.eq(moon.normalize({ objects = { result = { status = {} } } }, dev).state, "unknown")
    T.eq(moon.normalize({ objects = { err = "HTTP/1.1 503 Service Unavailable" } }, dev).state, "unknown")
    T.eq(moon.normalize({}, dev).state, "unknown")
  end,
  test_moonraker_requests_meta_once = function(T)
    local prev = { file = "benchy_0.2mm_PLA.gcode" }
    for _, r in ipairs(moon.requests(dev, prev)) do T.ok(r.key ~= "meta") end
  end,
  test_moonraker_followup_meta = function(T)
    local r = { objects = fx("moonraker_printing") }
    local f = moon.followUp(r, dev, { file = "other.gcode" })
    T.eq(f[1].key, "meta"); T.eq(f[1].path, "/server/files/metadata?filename=benchy_0.2mm_PLA.gcode")
    T.eq(moon.followUp(r, dev, { file = "benchy_0.2mm_PLA.gcode", metaOk = true }), nil)
    T.eq(moon.followUp({ objects = fx("moonraker_idle") }, dev, nil), nil)
  end,
  test_moonraker_meta_retry = function(T)
    local r = { objects = fx("moonraker_printing"), meta = { err = "timeout" } }
    local st = moon.normalize(r, dev, nil)
    T.ok(not st.metaOk)
    T.eq(moon.followUp(r, dev, st)[1].key, "meta")
    local r2 = { objects = fx("moonraker_printing"), meta = fx("moonraker_meta_benchy") }
    local st2 = moon.normalize(r2, dev, st)
    T.ok(st2.metaOk)
    T.eq(moon.followUp(r, dev, st2), nil)
    -- carried forward on a poll that skipped meta
    local st3 = moon.normalize({ objects = fx("moonraker_printing") }, dev, st2)
    T.ok(st3.metaOk); T.eq(moon.followUp({ objects = fx("moonraker_printing") }, dev, st3), nil)
    -- success without an estimate still counts as fetched
    local st4 = moon.normalize({ objects = fx("moonraker_printing"), meta = { result = {} } }, dev, nil)
    T.ok(st4.metaOk); T.eq(st4.estimated, nil)
  end,
  test_moonraker_thumb_spaces = function(T)
    local objs = fx("moonraker_printing")
    objs.result.status.print_stats.filename = "my dir/Case main.gcode"
    local meta = { result = { estimated_time = 100, thumbnails = { { width = 32, height = 32, relative_path = ".thumbs/Case main-32x32.png" } } } }
    local st = moon.normalize({ objects = objs, meta = meta }, dev)
    T.eq(st.thumbs[1].url, "/server/files/gcodes/my%20dir/.thumbs/Case%20main-32x32.png")
  end,
  test_moonraker_requests_base = function(T)
    local keys = {}
    for _, r in ipairs(moon.requests(dev, nil)) do keys[r.key] = r.path end
    T.ok(keys.objects and keys.objects:find("/printer/objects/query?webhooks", 1, true) == 1)
    T.ok(keys.history)
  end,
  test_moonraker_sensor_cache = function(T)
    local d2 = { id = "moonraker:cache:1", host = "x", port = 7125 }
    local keys = {}
    for _, r in ipairs(moon.requests(d2, nil)) do keys[r.key] = r.path end
    T.eq(keys.list, "/printer/objects/list")
    moon.normalize({ list = { result = { objects = { "webhooks", "filament_switch_sensor runout" } } } }, d2)
    keys = {}
    for _, r in ipairs(moon.requests(d2, nil)) do keys[r.key] = r.path end
    T.eq(keys.list, nil)
    T.ok(keys.objects:find("filament_switch_sensor%20runout", 1, true))
  end,
  test_moonraker_probe = function(T)
    T.eq(moon.probe.port, 7125); T.eq(moon.probe.path, "/printer/info")
    T.eq(moon.probe.match(200, { result = { hostname = "voron" } }), { hostname = "voron" })
    T.eq(moon.probe.match(200, { result = {} }), nil)
    T.eq(moon.probe.match(404, { result = { hostname = "voron" } }), nil)
    T.eq(moon.probe.match(200, nil), nil)
  end,

  -- Minor 4: printing -> standby (Klipper restarted) reads the history's
  -- last job to tell how the print ended
  test_moonraker_standby_after_printing_history = function(T)
    local function standby(status_, jobId)
      local h = fx("moonraker_history")
      h.result.jobs[1].status = status_
      if jobId then h.result.jobs[1].job_id = jobId end
      return { objects = fx("moonraker_idle"), history = h }
    end
    local prev = { state = "printing", jobId = "00000B", elapsed = 100 }
    local st = moon.normalize(standby("completed"), dev, prev)
    T.eq(st.state, "complete"); T.near(st.elapsed, 2719.544, 1e-3)
    T.eq(moon.normalize(standby("cancelled"), dev, prev).state, "cancelled")
    for _, hs in ipairs({ "error", "klippy_shutdown", "interrupted", "klippy_disconnect", "server_exit" }) do
      st = moon.normalize(standby(hs), dev, prev)
      T.eq(st.state, "error", hs); T.eq(st.message, "Klipper restarted", hs)
    end
    -- still in progress, or another job, or unknown status: plain idle
    T.eq(moon.normalize(standby("in_progress"), dev, prev).state, "idle")
    T.eq(moon.normalize(standby("completed", "00000C"), dev, prev).state, "idle")
    -- not printing before: standby is idle whatever the history says
    T.eq(moon.normalize(standby("error"), dev, { state = "idle", jobId = "00000B" }).state, "idle")
    T.eq(moon.normalize(standby("error"), dev, nil).state, "idle")
    -- no history reply: idle
    T.eq(moon.normalize({ objects = fx("moonraker_idle") }, dev, prev).state, "idle")
  end,
}
