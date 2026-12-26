-- Moonraker (Klipper) backend. Read-only GETs, no auth.
local status = require("applets.PrintWatch.status")
local util = require("applets.PrintWatch.backends.util")

local M = {}
M.kind = "fdm"
M.defaultPort = 7125

local BASE_QUERY = "webhooks&print_stats&virtual_sdcard&display_status"
local SENSOR_PREFIX = "filament_switch_sensor "

-- filament sensor object names per device id, learnt from /printer/objects/list
local sensorCache = {}

-- JSON null decodes to a userdata sentinel on the device; util treats it as absent.
local val, tbl, urlencode = util.val, util.tbl, util.urlencode

function M.requests(dev, prev)
  local reqs = {}
  local sensors = sensorCache[dev.id]
  if not sensors then
    reqs[#reqs + 1] = { path = "/printer/objects/list", key = "list" }
  end
  local q = BASE_QUERY
  for _, name in ipairs(sensors or {}) do
    q = q .. "&" .. urlencode(name)
  end
  reqs[#reqs + 1] = { path = "/printer/objects/query?" .. q, key = "objects" }
  reqs[#reqs + 1] = { path = "/server/history/list?limit=1&order=desc", key = "history" }
  return reqs
end

local function currentFile(responses)
  local objs = tbl(responses and responses.objects)
  local res = objs and tbl(objs.result)
  local st = res and tbl(res.status)
  local ps = st and tbl(st.print_stats)
  local f = ps and val(ps.filename)
  if type(f) == "string" and f ~= "" then return f end
  return nil
end

-- The filename is only known after the objects reply, so the metadata request
-- is a second phase: returns it until metadata was fetched for the current file.
function M.followUp(responses, dev, prev)
  local file = currentFile(responses)
  if file and not (prev and prev.file == file and prev.metaOk) then
    return { { path = "/server/files/metadata?filename=" .. urlencode(file), key = "meta" } }
  end
  return nil
end

local function unknown()
  return status.finish({ state = "unknown", kind = "fdm", leftEstimated = false })
end

local function noteSensors(responses, dev)
  local list = tbl(responses.list)
  local res = list and tbl(list.result)
  local objs = res and tbl(res.objects)
  if not objs then return end
  local names = {}
  for _, n in ipairs(objs) do
    if type(n) == "string" and n:sub(1, #SENSOR_PREFIX) == SENSOR_PREFIX then names[#names + 1] = n end
  end
  sensorCache[dev.id] = names
end

local function thumbsFrom(meta, file)
  local list = tbl(meta.thumbnails)
  if not list then return nil end
  local dir = file:match("^(.*)/[^/]*$")
  local out = {}
  for _, t in ipairs(list) do
    if type(t) == "table" and type(t.relative_path) == "string" then
      out[#out + 1] = {
        w = t.width, h = t.height,
        url = "/server/files/gcodes/" .. urlencode((dir and (dir .. "/") or "") .. t.relative_path),
      }
    end
  end
  if #out == 0 then return nil end
  return out
end

-- History statuses of a job that ended without print_stats saying so
-- (Klipper restarted mid-print: print_stats goes straight to standby).
local HISTORY_FAILED = { error = true, klippy_shutdown = true, klippy_disconnect = true,
                         interrupted = true, server_exit = true }
local RESTARTED = "Klipper restarted"

-- printing -> standby: the history's last job, when it is the job that was
-- printing, tells how it ended. Returns the state, or nil (then idle, which
-- the events read as cancelled).
local function endedFromHistory(job, prev, st)
  if not (job and prev and status.isActive(prev.state)) then return nil end
  if prev.jobId ~= nil and prev.jobId ~= st.jobId then return nil end
  local hs = val(job.status)
  local dur = val(job.print_duration)
  if hs == "completed" then
    if type(dur) == "number" and dur > 0 then st.elapsed = dur end
    return "complete"
  elseif hs == "cancelled" then
    return "cancelled"
  elseif type(hs) == "string" and HISTORY_FAILED[hs] then
    st.message = RESTARTED
    return "error"
  end
  return nil
end

function M.normalize(responses, dev, prev)
  responses = responses or {}
  if responses.list then noteSensors(responses, dev) end
  local objs = tbl(responses.objects)
  if not objs or objs.err then return unknown() end
  local res = tbl(objs.result)
  local s = res and tbl(res.status)
  if not s then return unknown() end
  local webhooks = tbl(s.webhooks)
  local ps = tbl(s.print_stats)
  if not webhooks or not ps then return unknown() end

  local st = { kind = "fdm", leftEstimated = false }
  local file = currentFile(responses)
  st.file = file
  local vs = tbl(s.virtual_sdcard)
  st.progress = vs and type(val(vs.progress)) == "number" and vs.progress or nil
  st.elapsed = type(val(ps.print_duration)) == "number" and ps.print_duration or nil

  local hist = tbl(responses.history)
  local hres = hist and tbl(hist.result)
  local jobs = hres and tbl(hres.jobs)
  local job = jobs and tbl(jobs[1])
  if job and val(job.job_id) ~= nil then st.jobId = tostring(job.job_id) end

  -- estimated time and thumbnails: fresh meta, else carried from prev for the same file
  local meta = tbl(responses.meta)
  local mres = meta and not meta.err and tbl(meta.result)
  if mres and file then
    st.estimated = type(val(mres.estimated_time)) == "number" and mres.estimated_time or nil
    st.thumbs = thumbsFrom(mres, file)
    st.metaOk = true
  elseif prev and file and prev.file == file then
    st.estimated = prev.estimated
    st.thumbs = prev.thumbs
    st.metaOk = prev.metaOk
  end
  if st.estimated and st.estimated > 0 and st.elapsed then
    st.left = math.max(0, st.estimated - st.elapsed)
  end

  local wh = val(webhooks.state)
  if wh == "error" or wh == "shutdown" then
    st.state = "error"
    st.message = val(webhooks.state_message)
  elseif wh == "startup" then
    st.state = "unknown"
  else
    local pst = val(ps.state)
    if pst == "printing" then
      st.state = "printing"
    elseif pst == "paused" then
      st.state = "paused"
      for k, v in pairs(s) do
        if type(k) == "string" and k:sub(1, #SENSOR_PREFIX) == SENSOR_PREFIX
            and type(v) == "table" and val(v.filament_detected) == false then
          st.state = "attention"
          st.message = "Filament runout"
        end
      end
      local ds = tbl(s.display_status)
      local msg = ds and val(ds.message)
      if type(msg) == "string" and msg ~= "" then
        st.state = "attention"
        st.message = msg
      end
    elseif pst == "complete" then
      st.state = "complete"
    elseif pst == "cancelled" then
      st.state = "cancelled"
    elseif pst == "error" then
      st.state = "error"
      local m = val(ps.message)
      st.message = (type(m) == "string" and m ~= "") and m or nil
    elseif pst == "standby" then
      st.state = endedFromHistory(job, prev, st) or "idle"
    else
      st.state = "unknown"
    end
  end
  return status.finish(st)
end

M.probe = {
  port = 7125,
  path = "/printer/info",
  match = function(code, body, headers)
    local res = type(body) == "table" and body.result
    if code == 200 and type(res) == "table" and res.hostname ~= nil then
      return { hostname = res.hostname }
    end
    return nil
  end,
}

return M
