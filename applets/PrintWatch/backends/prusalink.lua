-- PrusaLink backend (Prusa MK4/MINI/XL etc). Read-only GETs, authenticated
-- with the X-Api-Key header when the printer has an API key, else HTTP
-- Digest with the username and password.
local status = require("applets.PrintWatch.status")
local util = require("applets.PrintWatch.backends.util")

local M = {}
M.kind = "fdm"
M.defaultPort = 80

local val, tbl, num, str = util.val, util.tbl, util.num, util.str

local STATES = {
  PRINTING = "printing", PAUSED = "paused", ATTENTION = "attention",
  FINISHED = "complete", STOPPED = "cancelled", ERROR = "error",
  IDLE = "idle", READY = "idle", BUSY = "idle",
}

local function headersFor(dev)
  if dev and type(dev.apikey) == "string" and dev.apikey ~= "" then
    return { ["X-Api-Key"] = dev.apikey }
  end
  return nil
end

-- request headers for any GET to this device (thumbnails too)
M.headers = headersFor

-- auth = "digest" only takes effect when the device has a username and
-- password (http.request skips Digest otherwise).
function M.requests(dev, prev)
  return { { path = "/api/v1/status", key = "status", auth = "digest", headers = headersFor(dev) } }
end

-- A decoded response without an error marker, or nil.
local function good(r)
  r = tbl(r)
  if r and not r.err then return r end
  return nil
end

-- /api/v1/job (204 when there is no job) is a second phase: only worth asking
-- when the status reports a job, or when we saw one a moment ago.
function M.followUp(responses, dev, prev)
  local st = good(responses and responses.status)
  if not st then return nil end
  if tbl(st.job) or (prev and status.isActive(prev.state)) then
    return { { path = "/api/v1/job", key = "job", auth = "digest", headers = headersFor(dev) } }
  end
  return nil
end

local function unknown()
  return status.finish({ state = "unknown", kind = "fdm", leftEstimated = false })
end

local function nonNegative(n)
  if n and n >= 0 then return n end
  return nil
end

function M.normalize(responses, dev, prev)
  responses = responses or {}
  local s = good(responses.status)
  local printer = s and tbl(s.printer)
  local pstate = printer and val(printer.state)
  if type(pstate) ~= "string" then return unknown() end

  local out = { kind = "fdm", leftEstimated = false }
  out.state = STATES[pstate] or "unknown"
  if out.state == "attention" then out.message = "Needs attention" end

  -- the job reply carries the file; the status job block carries the numbers
  local job = good(responses.job)
  local sj = tbl(s.job)
  local function pick(key)
    local v = job and num(job[key])
    if v == nil and sj then v = num(sj[key]) end
    return v
  end
  local p = pick("progress")
  out.progress = p and p / 100 or nil
  out.left = nonNegative(pick("time_remaining"))
  out.elapsed = nonNegative(pick("time_printing"))
  local id = (job and val(job.id)) or (sj and val(sj.id))
  if id ~= nil then out.jobId = tostring(id) end

  local file = job and tbl(job.file)
  if file then
    out.file = str(file.display_name) or str(file.name)
    local refs = tbl(file.refs)
    local thumb = refs and str(refs.thumbnail)
    if thumb then out.thumbs = { { url = thumb } } end
  elseif prev and out.jobId and prev.jobId == out.jobId then
    out.file = prev.file
    out.thumbs = prev.thumbs
  end
  -- FINISHED/STOPPED report no job: keep what the finished print was
  if (out.state == "complete" or out.state == "cancelled") and out.jobId == nil and prev then
    out.jobId = prev.jobId
    out.file = prev.file
    out.thumbs = prev.thumbs
    if out.progress == nil then out.progress = prev.progress end
  end
  return status.finish(out)
end

M.probe = {
  port = 80,
  path = "/api/v1/info",
  match = function(code, body, headers)
    if code == 401 then
      local h = headers and headers["www-authenticate"]
      if type(h) == "string" and h:find('realm="Printer API"', 1, true) then
        return { hostname = nil }
      end
      return nil
    end
    if code == 200 and type(body) == "table" and (body.serial ~= nil or body.hostname ~= nil) then
      return { hostname = str(body.hostname) }
    end
    return nil
  end,
}

return M
