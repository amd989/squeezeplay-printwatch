-- Shared Status helpers used by every backend.
local M = {}

M.ACTIVE = { printing = true, paused = true, attention = true }

function M.isActive(state)
  return M.ACTIVE[state] == true
end

-- Remaining seconds from progress (0..1) and elapsed seconds, or nil when the
-- inputs are too small to extrapolate from.
function M.estimateLeft(progress, elapsed)
  if type(progress) ~= "number" or type(elapsed) ~= "number" then return nil end
  if progress < 0.02 or elapsed < 300 then return nil end
  return math.floor(elapsed * (1 - progress) / progress + 0.5)
end

-- Fill `left` from the estimate when the backend gave none.
function M.finish(st)
  if st.left == nil then
    local est = M.estimateLeft(st.progress, st.elapsed)
    if est then
      st.left = est
      st.leftEstimated = true
    end
  end
  st.leftEstimated = st.leftEstimated == true
  return st
end

-- Progress-rate estimate, for backends that give progress but neither time
-- left nor elapsed time (Mariner). memo is a table the caller keeps; per
-- device it holds the first monotonic time and progress seen while printing
-- the current job. After RATE_MIN_SECS and RATE_MIN_PROGRESS of progress:
--   left = (1 - p) * (t - t0) / (p - p0), leftEstimated = true
-- It starts again on a new jobId, when progress goes back, or when the
-- printer is not printing (a pause would skew the rate). "unknown" (a
-- reply that could not be read) changes nothing. Returns st.
M.RATE_MIN_SECS = 300
M.RATE_MIN_PROGRESS = 0.01

function M.rateEstimate(memo, deviceId, st, t)
  if type(st) ~= "table" or st.state == "unknown" then return st end
  local p = st.progress
  if st.state ~= "printing" or type(p) ~= "number" or type(t) ~= "number" then
    memo[deviceId] = nil
    return st
  end
  local job = st.jobId or ""
  local m = memo[deviceId]
  if not m or m.jobId ~= job or p < m.p0 then
    m = { jobId = job, t0 = t, p0 = p }
    memo[deviceId] = m
  end
  if st.left == nil then
    local dt, dp = t - m.t0, p - m.p0
    if dt >= M.RATE_MIN_SECS and dp >= M.RATE_MIN_PROGRESS then
      st.left = math.floor((1 - p) * dt / dp + 0.5)
      if st.left < 0 then st.left = 0 end
      st.leftEstimated = true
    end
  end
  return st
end

return M
