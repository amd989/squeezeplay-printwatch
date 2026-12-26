local events = require("applets.PrintWatch.events")

local function S(state, extra)
  local st = { state = state, jobId = "j1" }
  for k, v in pairs(extra or {}) do st[k] = v end
  return st
end

local function T0(h) return os.time{year=2026, month=12, day=15, hour=h, min=0} end

return {
  -- a removed printer: its open events go (not as dismissed) and its last
  -- state is forgotten, so adding it again starts clean
  test_forget_device = function(T)
    local ev = events.new({})
    ev:observe("a", S("printing"), 0, 0, true)
    ev:observe("b", S("printing"), 0, 0, true)
    ev:observe("a", S("complete"), 5, 0, true)
    ev:observe("b", S("complete"), 5, 0, true)
    ev.changed = false
    ev:forgetDevice("a")
    T.eq(#ev.store.open, 1); T.eq(ev.store.open[1].device, "b")
    T.eq(ev.store.last.a, nil); T.ok(ev.store.last.b ~= nil)
    T.eq(ev.store.dismissed["a|j1|done"], nil, "not recorded as dismissed")
    T.eq(ev.changed, true)
    -- back as idle: no event from the old printing state
    T.eq(#ev:observe("a", S("idle"), 10, 0, true), 0)
    ev.changed = false
    ev:forgetDevice("missing")
    T.eq(ev.changed, false)
  end,
  test_first_seen_error_silent = function(T)  -- klipper today
    local ev = events.new({}); T.eq(#ev:observe("k", S("error"), 1000, 0, true), 0)
  end,
  test_done = function(T)
    local ev = events.new({}); ev:observe("a", S("printing"), 0, 0, true)
    local e = ev:observe("a", S("complete"), 5, 0, true); T.eq(e[1].kind, "done"); T.eq(e[1].id, "a|j1|done")
  end,
  test_failed_attention_cancelled = function(T)
    local ev = events.new({}); ev:observe("a", S("printing"), 0, 0, true)
    local e = ev:observe("a", S("error", { message = "thermal runaway" }), 5, 0, true)
    T.eq(#e, 1); T.eq(e[1].kind, "failed"); T.eq(e[1].message, "thermal runaway")
    local ev2 = events.new({}); ev2:observe("a", S("printing"), 0, 0, true)
    local e2 = ev2:observe("a", S("attention", { message = "filament runout" }), 5, 0, true)
    T.eq(#e2, 1); T.eq(e2[1].kind, "attention"); T.eq(e2[1].message, "filament runout")
    local ev3 = events.new({}); ev3:observe("a", S("printing"), 0, 0, true)
    local e3 = ev3:observe("a", S("cancelled"), 5, 0, true)
    T.eq(#e3, 1); T.eq(e3[1].kind, "cancelled")
    -- paused -> attention also raises
    local ev4 = events.new({}); ev4:observe("a", S("paused"), 0, 0, true)
    T.eq(ev4:observe("a", S("attention"), 5, 0, true)[1].kind, "attention")
  end,
  test_paused_by_owner_silent = function(T)
    local ev = events.new({}); ev:observe("a", S("printing"), 0, 0, true); T.eq(#ev:observe("a", S("paused"), 5, 0, true), 0)
  end,
  test_idle_after_print = function(T)
    local ev = events.new({}); ev:observe("a", S("printing", { progress = 0.995 }), 0, 0, true)
    T.eq(ev:observe("a", S("idle"), 5, 0, true)[1].kind, "done")
    local ev2 = events.new({}); ev2:observe("a", S("printing", { progress = 0.4 }), 0, 0, true)
    T.eq(ev2:observe("a", S("idle"), 5, 0, true)[1].kind, "cancelled")
  end,
  test_blip_no_event = function(T)   -- Review Focus 2
    local ev = events.new({}); ev:observe("a", S("printing"), 0, 0, true)
    T.eq(#ev:observe("a", nil, 30, 30, true), 0); T.eq(#ev:observe("a", S("printing"), 35, 0, true), 0)
  end,
  test_lost_after_60 = function(T)
    local ev = events.new({}); ev:observe("a", S("printing"), 0, 0, true)
    local e = ev:observe("a", nil, 61, 61, true)
    T.eq(#e, 1); T.eq(e[1].kind, "lost"); T.eq(e[1].id, "a|j1|lost")
    T.eq(#ev:observe("a", nil, 70, 70, true), 0)
    T.eq(#ev:active(), 1)
    T.eq(#ev:observe("a", S("printing"), 75, 0, true), 0)
    T.eq(#ev:active(), 0)
  end,
  test_lost_again_after_recovery = function(T)
    local ev = events.new({}); ev:observe("a", S("printing"), 0, 0, true)
    T.eq(#ev:observe("a", nil, 61, 61, true), 1)
    T.eq(#ev:observe("a", nil, 70, 70, true), 0)
    T.eq(#ev:observe("a", nil, 80, 80, true), 0)
    ev:observe("a", S("printing"), 90, 0, true); T.eq(#ev:active(), 0)
    local e = ev:observe("a", nil, 200, 61, true)
    T.eq(#e, 1); T.eq(e[1].kind, "lost")
  end,
  test_lost_closed_by_unknown = function(T)
    local ev = events.new({}); ev:observe("a", S("printing"), 0, 0, true)
    ev:observe("a", nil, 61, 61, true); T.eq(#ev:active(), 1)
    T.eq(#ev:observe("a", S("unknown"), 70, 0, true), 0)
    T.eq(#ev:active(), 0)
  end,
  test_lost_dismissed_then_recovers = function(T)
    local ev = events.new({}); ev:observe("a", S("printing"), 0, 0, true)
    ev:observe("a", nil, 61, 61, true); ev:dismiss("a|j1|lost")
    T.eq(#ev:observe("a", nil, 70, 70, true), 0)
    ev:observe("a", S("printing"), 80, 0, true)
    T.eq(#ev:observe("a", nil, 200, 61, true), 1)
  end,
  test_attention_again_same_job = function(T)
    local ev = events.new({}); ev:observe("a", S("printing"), 0, 0, true)
    T.eq(#ev:observe("a", S("attention"), 5, 0, true), 1)
    ev:dismiss("a|j1|attention")
    ev:observe("a", S("printing"), 10, 0, true)
    local e = ev:observe("a", S("attention"), 20, 0, true)
    T.eq(#e, 1); T.eq(e[1].kind, "attention")
  end,
  test_changed_not_set_by_progress = function(T)
    local ev = events.new({})
    ev:observe("a", S("printing", { progress = 0.10 }), 0, 0, true)
    ev.changed = false   -- the caller resets this after saving settings
    ev:observe("a", S("printing", { progress = 0.20 }), 5, 0, true)
    ev:observe("a", S("printing", { progress = 0.30 }), 10, 0, true)
    T.eq(ev.changed, false)
    ev:observe("a", S("printing", { progress = 0.995 }), 15, 0, true)
    T.eq(ev.changed, true)
  end,
  test_touch_offline_no_lost = function(T)
    local ev = events.new({}); ev:observe("a", S("printing"), 0, 0, true)
    T.eq(#ev:observe("a", nil, 120, 120, false), 0)
  end,
  test_restart_catch_up = function(T)
    local store = {}; local ev = events.new(store); ev:observe("a", S("printing"), 0, 0, true)
    local ev2 = events.new(store)   -- simulated reboot, same persisted table
    T.eq(ev2:observe("a", S("complete"), 900, 0, true)[1].kind, "done")
  end,
  test_dismissed_never_again = function(T)
    local store = {}; local ev = events.new(store); ev:observe("a", S("printing"), 0, 0, true)
    ev:observe("a", S("complete"), 5, 0, true); ev:dismiss("a|j1|done")
    T.eq(#ev:active(), 0)
    -- reboot with the printing state still on file (saved before the
    -- complete): the persisted dismissal keeps the catch-up from raising.
    -- (A reprint of the same jobId, printing after a stop, raises again:
    -- test_reprint_same_job_done_again.)
    store.last.a = { state = "printing", jobId = "j1" }
    local ev2 = events.new(store)
    T.eq(#ev2:observe("a", S("complete"), 20, 0, true), 0)
    T.eq(#ev2:active(), 0)
  end,
  test_dismissed_bounded = function(T)
    local store = {}; local ev = events.new(store)
    for i = 1, 60 do
      store.open = store.open or {}
      table.insert(store.open, { id = "x|j" .. i .. "|done", device = "x", kind = "done", at = i })
      ev:dismiss("x|j" .. i .. "|done")
    end
    local n = 0; for _ in pairs(store.dismissed) do n = n + 1 end
    T.eq(n, 50)
    T.eq(store.dismissed["x|j60|done"], true); T.eq(store.dismissed["x|j1|done"], nil)
  end,
  test_no_duplicates = function(T)
    local store = {}; local ev = events.new(store)
    ev:observe("a", S("printing"), 0, 0, true); ev:observe("a", S("complete"), 5, 0, true)
    -- reset last so the same transition fires again while the event is still open
    store.last.a = { state = "printing", jobId = "j1" }
    T.eq(#ev:observe("a", S("complete"), 6, 0, true), 0)
    T.eq(#ev:active(), 1)
  end,
  test_done_clears_on_next_print = function(T)
    local ev = events.new({}); ev:observe("a", S("printing"), 0, 0, true)
    ev:observe("a", S("complete"), 5, 0, true); T.eq(#ev:active(), 1)
    ev:observe("a", S("printing", { jobId = "j2" }), 10, 0, true)
    T.eq(#ev:active(), 0)
  end,
  test_done_stays_for_same_job = function(T)
    local ev = events.new({}); ev:observe("a", S("printing"), 0, 0, true)
    ev:observe("a", S("complete"), 5, 0, true)
    ev:observe("a", S("complete"), 10, 0, true)
    T.eq(#ev:active(), 1)
  end,
  test_severity_order = function(T)
    local ev = events.new({})
    ev:observe("a", S("printing"), 0, 0, true); ev:observe("b", S("printing"), 0, 0, true)
    ev:observe("a", S("complete"), 5, 0, true); ev:observe("b", S("error"), 6, 0, true)
    local act = ev:active()
    T.eq(#act, 2); T.eq(act[1].kind, "failed"); T.eq(act[2].kind, "done")
  end,
  test_cancelled_expires = function(T)
    local ev = events.new({}); ev:observe("a", S("printing"), 0, 0, true)
    ev:observe("a", S("cancelled"), 100, 0, true)
    ev:tick(100 + 599); T.eq(#ev:active(), 1)
    ev:tick(100 + 601); T.eq(#ev:active(), 0)
  end,
  test_tick_keeps_failed = function(T)
    local ev = events.new({}); ev:observe("a", S("printing"), 0, 0, true)
    ev:observe("a", S("error"), 100, 0, true)
    ev:tick(100 + 100000); T.eq(#ev:active(), 1)
  end,
  test_unknown_ignored = function(T)   -- R8
    local ev = events.new({}); ev:observe("a", S("printing"), 0, 0, true)
    T.eq(#ev:observe("a", S("unknown"), 5, 0, true), 0)
    local e = ev:observe("a", S("complete"), 10, 0, true)
    T.eq(#e, 1); T.eq(e[1].kind, "done")
    local ev2 = events.new({}); ev2:observe("a", S("printing"), 0, 0, true)
    T.eq(#ev2:observe("a", S("unknown"), 5, 0, true), 0)
    T.eq(#ev2:observe("a", S("unknown"), 10, 0, true), 0)
    T.eq(#ev2:active(), 0)
  end,
  test_unknown_keeps_last = function(T)   -- R8
    local store = {}; local ev = events.new(store); ev:observe("a", S("printing", { progress = 0.5 }), 0, 0, true)
    ev:observe("a", S("unknown"), 5, 0, true)
    T.eq(store.last.a.state, "printing"); T.eq(store.last.a.progress, 0.5)
  end,
  test_changed_flag = function(T)
    local ev = events.new({}); T.eq(ev.changed, false)
    ev:observe("a", S("printing"), 0, 0, true); T.eq(ev.changed, true)
  end,
  test_quiet = function(T)
    T.eq(events.quiet(os.time{year=2026,month=12,day=15,hour=23,min=0}), true)
    T.eq(events.quiet(os.time{year=2026,month=12,day=15,hour=8,min=0}), false)
    T.eq(events.shouldSound("failed", os.time{year=2026,month=12,day=15,hour=0,min=0}), false)
    T.eq(events.shouldWake("failed", os.time{year=2026,month=12,day=15,hour=0,min=0}), true)
    T.eq(events.shouldWake("done", os.time{year=2026,month=12,day=15,hour=0,min=0}), false)
  end,
  test_sound_wake_daytime = function(T)
    T.eq(events.shouldSound("done", T0(12)), true)
    T.eq(events.shouldWake("done", T0(12)), true)
    T.eq(events.shouldSound("cancelled", T0(12)), false)
    T.eq(events.shouldWake("cancelled", T0(12)), false)
  end,
  -- R36b: before NTP sets the clock (year < 2010) it counts as quiet hours
  test_quiet_invalid_clock = function(T)
    T.eq(events.clockValid(0), false)
    T.eq(events.clockValid(3726), false)
    T.eq(events.clockValid(T0(12)), true)
    T.eq(events.quiet(0), true)
    T.eq(events.quiet(3726, 12, 12), true, "even with quiet hours turned off")
    T.eq(events.shouldSound("done", 3726), false)
    T.eq(events.shouldSound("failed", 3726), false)
    T.eq(events.shouldWake("done", 3726), false)
    T.eq(events.shouldWake("failed", 3726), true)
    T.eq(events.shouldWake("lost", 3726), true)
    T.eq(events.shouldWake("attention", 3726), true)
  end,
  -- R36b: an event raised before NTP gets the first valid time, keeping a
  -- lost event's since offset; a cancelled does not expire on the jump
  test_restamp_after_clock_set = function(T)
    local ev = events.new({})
    ev:observe("a", S("printing"), 3000, 0, true)
    ev:observe("a", S("cancelled"), 3726, 0, true)
    ev:observe("b", S("printing"), 3000, 0, true)
    local lost = ev:observe("b", nil, 3730, 70, true)[1]
    lost.since = 3730 - 70
    ev.changed = false
    ev:tick(3800)                       -- clock still invalid: unchanged
    T.eq(#ev:active(), 2); T.eq(ev.changed, false)
    local real = T0(20)
    ev:tick(real)
    T.eq(#ev:active(), 2, "cancelled kept after the jump")
    T.eq(ev.changed, true)
    for _, e in ipairs(ev.store.open) do
      T.eq(e.at, real, e.kind .. " at")
      if e.kind == "lost" then T.eq(e.since, real - 70, "since keeps its offset") end
    end
    ev:tick(real + 599); T.eq(#ev:active(), 2)
    ev:tick(real + 601); T.eq(#ev:active(), 1, "cancelled expires 600 s after the re-stamp")
  end,
  test_restamp_leaves_valid_events = function(T)
    local ev = events.new({})
    local t = T0(12)
    ev:observe("a", S("printing"), t, 0, true)
    ev:observe("a", S("cancelled"), t + 10, 0, true)
    ev.changed = false
    ev:tick(t + 20)
    T.eq(ev.store.open[1].at, t + 10); T.eq(ev.changed, false)
    ev:tick(t + 10 + 600); T.eq(#ev:active(), 0)
  end,
  test_quiet_custom_hours = function(T)
    T.eq(events.quiet(os.time{year=2026,month=12,day=15,hour=13,min=0}, 12, 14), true)
    T.eq(events.quiet(os.time{year=2026,month=12,day=15,hour=15,min=0}, 12, 14), false)
  end,

  -- Important 2: a reprint of the same file (same jobId on Mariner and
  -- OctoPrint) raises Done again after the first Done was dismissed
  test_reprint_same_job_done_again = function(T)
    local ev = events.new({})
    ev:observe("m", S("printing"), 0, 0, true)
    local e = ev:observe("m", S("complete"), 5, 0, true)
    T.eq(e[1].kind, "done")
    ev:dismiss(e[1].id)
    T.eq(ev.store.dismissed["m|j1|done"], true)
    T.eq(#ev:observe("m", S("idle"), 10, 0, true), 0)
    T.eq(#ev:observe("m", S("printing"), 20, 0, true), 0)
    T.eq(ev.store.dismissed["m|j1|done"], nil, "forgotten when the reprint starts")
    e = ev:observe("m", S("complete"), 30, 0, true)
    T.eq(#e, 1); T.eq(e[1].kind, "done"); T.eq(e[1].at, 30)
  end,
  -- an open Done is closed when the same-jobId reprint starts, so the
  -- reprint's own finish raises a fresh Done
  test_reprint_closes_open_done = function(T)
    local ev = events.new({})
    ev:observe("m", S("printing"), 0, 0, true)
    ev:observe("m", S("complete"), 5, 0, true)
    ev:observe("m", S("idle"), 10, 0, true)
    T.eq(#ev.store.open, 1)
    T.eq(#ev:observe("m", S("printing"), 20, 0, true), 0)
    T.eq(#ev.store.open, 0, "stale done closed")
    T.eq(ev.store.dismissed["m|j1|done"], nil, "closed, not dismissed")
    local e = ev:observe("m", S("complete"), 30, 0, true)
    T.eq(#e, 1); T.eq(e[1].kind, "done")
  end,
  -- Mariner: done is idle after >= 99 %; the reprint of that file raises again
  test_reprint_mariner_idle_done = function(T)
    local ev = events.new({})
    ev:observe("m", S("printing", { progress = 0.5 }), 0, 0, true)
    ev:observe("m", S("printing", { progress = 1 }), 5, 0, true)
    local e = ev:observe("m", S("idle", { progress = 0 }), 10, 0, true)
    T.eq(e[1].kind, "done"); ev:dismiss(e[1].id)
    ev:observe("m", S("printing", { progress = 0.1 }), 20, 0, true)
    ev:observe("m", S("printing", { progress = 1 }), 30, 0, true)
    e = ev:observe("m", S("idle", { progress = 0 }), 40, 0, true)
    T.eq(#e, 1); T.eq(e[1].kind, "done")
  end,
  -- a reprint also clears an open cancelled screen and its dismissed ids
  test_reprint_closes_cancelled = function(T)
    local ev = events.new({})
    ev:observe("m", S("printing"), 0, 0, true)
    local e = ev:observe("m", S("cancelled"), 5, 0, true)
    T.eq(e[1].kind, "cancelled")
    ev:observe("m", S("printing"), 20, 0, true)
    T.eq(#ev.store.open, 0)
    e = ev:observe("m", S("cancelled"), 30, 0, true)
    T.eq(#e, 1); T.eq(e[1].kind, "cancelled")
  end,
  -- resuming a pause is not a new print: an open done of the device stays
  test_resume_is_not_reprint = function(T)
    local ev = events.new({})
    ev:observe("a", S("printing", { jobId = "x" }), 0, 0, true)
    ev:observe("a", S("complete", { jobId = "x" }), 5, 0, true)
    ev:dismiss("a|x|done")
    ev:observe("a", S("printing", { jobId = "y" }), 10, 0, true)
    ev:observe("a", S("paused", { jobId = "y" }), 20, 0, true)
    ev:observe("a", S("printing", { jobId = "y" }), 30, 0, true)
    T.eq(ev.store.dismissed["a|x|done"], true, "other jobs keep their dismissals")
  end,
  -- Important 1: a printer that stops answering mid-print counts as active
  -- only until LOST_AFTER, or while its lost event is open
  test_want_active = function(T)
    local L = events.LOST_AFTER
    T.eq(L, 60)
    T.eq(events.wantActive(nil, 0, false), false)
    T.eq(events.wantActive({ state = "idle" }, 0, false), false)
    T.eq(events.wantActive({ state = "printing" }, 0, false), true)
    T.eq(events.wantActive({ state = "printing", reachable = true }, 0, false), true)
    T.eq(events.wantActive({ state = "paused", reachable = false }, L - 1, false), true)
    T.eq(events.wantActive({ state = "printing", reachable = false }, L, false), false)
    T.eq(events.wantActive({ state = "printing", reachable = false }, L, true), true)
    T.eq(events.wantActive({ state = "printing", reachable = false }, 86400, false), false)
    T.eq(events.wantActive({ state = "printing", reachable = false }, nil, false), true)
  end,
  test_lost_open = function(T)
    local ev = events.new({})
    ev:observe("a", S("printing"), 0, 0, true)
    T.eq(ev:lostOpen("a"), false)
    local e = ev:observe("a", nil, 70, 70, true)
    T.eq(e[1].kind, "lost"); T.eq(ev:lostOpen("a"), true); T.eq(ev:lostOpen("b"), false)
    ev:dismiss(e[1].id)
    T.eq(ev:lostOpen("a"), false)
    T.eq(#ev:observe("a", nil, 100, 100, true), 0, "dismissed lost does not raise again")
  end,

  -- Minor 3: done and cancelled never cover a screen in use
  test_show_over = function(T)
    T.eq(events.showOver("failed"), "any"); T.eq(events.showOver("lost"), "any")
    T.eq(events.showOver("attention"), "any")
    T.eq(events.showOver("done"), "screensaver"); T.eq(events.showOver("cancelled"), "idle")
  end,
}
