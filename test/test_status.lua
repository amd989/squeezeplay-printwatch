local status = require("applets.PrintWatch.status")

return {
  test_status_estimate = function(T)
    T.eq(status.estimateLeft(0.5, 600), 600); T.eq(status.estimateLeft(0.01, 600), nil)
    T.eq(status.estimateLeft(0.5, 100), nil); T.eq(status.estimateLeft(nil, 600), nil)
  end,
  test_status_active = function(T)
    T.ok(status.isActive("printing")); T.ok(status.isActive("paused")); T.ok(status.isActive("attention"))
    T.ok(not status.isActive("idle")); T.ok(not status.isActive("complete")); T.ok(not status.isActive(nil))
  end,
  test_status_finish = function(T)
    local st = status.finish({ state = "printing", progress = 0.5, elapsed = 600 })
    T.eq(st.left, 600); T.eq(st.leftEstimated, true)
    local st2 = status.finish({ state = "printing", progress = 0.5, elapsed = 600, left = 99 })
    T.eq(st2.left, 99); T.eq(st2.leftEstimated, false)
    local st3 = status.finish({ state = "printing", progress = 0.5, elapsed = 100 })
    T.eq(st3.left, nil); T.eq(st3.leftEstimated, false)
  end,

  -- Important 3: progress-rate estimate (Mariner gives progress only)
  test_rate_estimate = function(T)
    local memo = {}
    local function P(p, job) return { state = "printing", progress = p, jobId = job or "f", leftEstimated = false } end
    local st = status.rateEstimate(memo, "m", P(0.10), 1000)
    T.eq(st.left, nil); T.eq(st.leftEstimated, false)
    -- 5 min but under 1 % progress: nothing yet
    st = status.rateEstimate(memo, "m", P(0.105), 1300)
    T.eq(st.left, nil)
    -- under 5 min with plenty of progress: nothing yet
    memo = {}
    status.rateEstimate(memo, "m", P(0.10), 1000)
    T.eq(status.rateEstimate(memo, "m", P(0.30), 1299).left, nil)
    -- 600 s for 30 %: the 60 % left takes 1200 s
    st = status.rateEstimate(memo, "m", P(0.40), 1600)
    T.eq(st.left, 1200); T.eq(st.leftEstimated, true)
    -- 1200 s for 10 % (slower start): the 80 % left takes 9600 s
    memo = {}
    status.rateEstimate(memo, "m", P(0.10), 0)
    T.eq(status.rateEstimate(memo, "m", P(0.20), 1200).left, 9600)
  end,
  test_rate_estimate_resets = function(T)
    local memo = {}
    local function P(p, job) return { state = "printing", progress = p, jobId = job or "f" } end
    status.rateEstimate(memo, "m", P(0.10), 0)
    -- a new job starts the clock again
    T.eq(status.rateEstimate(memo, "m", P(0.50, "g"), 600).left, nil)
    T.eq(memo.m.jobId, "g"); T.eq(memo.m.t0, 600)
    -- not printing forgets the device
    status.rateEstimate(memo, "m", { state = "paused", progress = 0.6, jobId = "g" }, 700)
    T.eq(memo.m, nil)
    -- "unknown" changes nothing
    status.rateEstimate(memo, "m", P(0.60, "g"), 800)
    status.rateEstimate(memo, "m", { state = "unknown" }, 900)
    T.eq(memo.m.t0, 800)
    -- progress going back (same file printed again) starts again
    status.rateEstimate(memo, "m", P(0.05, "g"), 1000)
    T.eq(memo.m.t0, 1000); T.eq(memo.m.p0, 0.05)
    -- other devices are separate
    status.rateEstimate(memo, "n", P(0.2), 1000)
    T.eq(memo.n.p0, 0.2); T.eq(memo.m.p0, 0.05)
  end,
  test_rate_estimate_keeps_backend_left = function(T)
    local memo = {}
    status.rateEstimate(memo, "a", { state = "printing", progress = 0.1, left = 50 }, 0)
    local st = status.rateEstimate(memo, "a", { state = "printing", progress = 0.5, left = 50, leftEstimated = false }, 1000)
    T.eq(st.left, 50); T.eq(st.leftEstimated, false)
    -- no progress: nothing
    st = status.rateEstimate(memo, "a", { state = "printing" }, 2000)
    T.eq(st.left, nil); T.eq(memo.a, nil)
  end,
}
