-- OctoPrint backend. API key sent as the X-Api-Key header, read-only GETs.
local status = require("applets.PrintWatch.status")
local util = require("applets.PrintWatch.backends.util")

local M = {}
M.kind = "fdm"
M.defaultPort = 80

local val, tbl, num, str, urlencode = util.val, util.tbl, util.num, util.str, util.urlencode

local STATES = {
  Printing = "printing", Cancelling = "printing",
  Pausing = "paused", Paused = "paused",
  Operational = "idle",
  Starting = "printing", ["Starting print from SD"] = "printing", Resuming = "printing",
  Finishing = "printing", ["Printing from SD"] = "printing",
}

local function headersFor(dev)
  if type(dev.apikey) == "string" and dev.apikey ~= "" then
    return { ["X-Api-Key"] = dev.apikey }
  end
  return nil
end

-- request headers for any GET to this device (thumbnails too)
M.headers = headersFor

function M.requests(dev, prev)
  return { { path = "/api/job", key = "job", headers = headersFor(dev) } }
end

-- A decoded response without an error marker, or nil.
local function good(r)
  r = tbl(r)
  if r and not r.err then return r end
  return nil
end

local function filePathOf(job)
  local j = job and tbl(job.job)
  local f = j and tbl(j.file)
  return f and (str(f.path) or str(f.name)) or nil, f
end

-- The thumbnail (Slicer Thumbnails plugin) lives on the file entry, which is
-- only worth fetching when the file changed or the last fetch did not work.
function M.followUp(responses, dev, prev)
  local path = filePathOf(good(responses and responses.job))
  if path and not (prev and prev.filePath == path and prev.metaOk) then
    return { { path = "/api/files/local/" .. urlencode(path), key = "files", headers = headersFor(dev) } }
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

local function thumbUrl(t)
  if t:match("^https?://") or t:sub(1, 1) == "/" then return t end
  return "/" .. t
end

function M.normalize(responses, dev, prev)
  responses = responses or {}
  local job = good(responses.job)
  local text = job and val(job.state)
  if type(text) ~= "string" then return unknown() end

  local out = { kind = "fdm", leftEstimated = false }
  if text:sub(1, 5) == "Error" or text:sub(1, 19) == "Offline after error" then
    out.state = "error"
    out.message = text
  else
    out.state = STATES[text] or "unknown"
  end

  local prog = tbl(job.progress)
  if prog then
    local c = num(prog.completion)
    out.progress = c and c / 100 or nil
    out.left = nonNegative(num(prog.printTimeLeft))
    out.elapsed = nonNegative(num(prog.printTime))
  end

  local path, file = filePathOf(job)
  if file then
    out.file = str(file.display) or str(file.name)
    if path then
      local date = val(file.date)
      out.jobId = path .. (date ~= nil and ("@" .. tostring(date)) or "")
    end
  end

  -- thumbnail: fresh files reply, else carried from prev for the same file
  out.filePath = path
  local files = good(responses.files)
  if files and path then
    local t = str(files.thumbnail)
    if t then out.thumbs = { { url = thumbUrl(t) } } end
    out.metaOk = true
  elseif prev and path and prev.filePath == path then
    out.thumbs = prev.thumbs
    out.metaOk = prev.metaOk
  end
  return status.finish(out)
end

local function match(code, body, headers)
  if code == 200 and type(body) == "table" and type(body.server) == "string" then
    local text = body.text
    if type(text) == "string" and text:sub(1, 9) == "OctoPrint" and not text:find("Moonraker", 1, true) then
      return { hostname = nil }
    end
    return nil
  end
  if code == 403 then
    -- a key is required: look for the API key hint in the headers or body
    local parts = {}
    for k, v in pairs(headers or {}) do parts[#parts + 1] = tostring(k) .. " " .. tostring(v) end
    if type(body) == "table" then
      for _, v in pairs(body) do
        if type(v) == "string" then parts[#parts + 1] = v end
      end
    end
    local hay = table.concat(parts, " "):lower()
    if hay:find("api key", 1, true) or hay:find("api-key", 1, true) then
      return { hostname = nil, needsKey = true }
    end
  end
  return nil
end

-- OctoPrint answers on 80 (haproxy / OctoPi) or 5000 (plain). M.probe is the
-- port 80 table (same shape as the other backends); M.probes lists both.
M.probes = {
  { port = 80, path = "/api/version", match = match },
  { port = 5000, path = "/api/version", match = match },
}
M.probe = M.probes[1]

return M
