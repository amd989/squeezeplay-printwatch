-- Mariner (resin printer) backend. No auth, GET /api/print_status.
local status = require("applets.PrintWatch.status")

local M = {}
M.kind = "resin"
M.defaultPort = 5000

local STATES = { PRINTING = "printing", STARTING_PRINT = "printing", PAUSED = "paused", IDLE = "idle" }

function M.requests(dev, prev)
  return { { path = "/api/print_status", key = "ps" } }
end

local function unknown()
  return status.finish({ state = "unknown", kind = "resin", leftEstimated = false })
end

function M.normalize(responses, dev)
  local ps = responses and responses.ps
  if type(ps) ~= "table" or ps.err or type(ps.state) ~= "string" then return unknown() end
  local file = type(ps.selected_file) == "string" and ps.selected_file or nil
  if file == "" then file = nil end
  local progress = type(ps.progress) == "number" and ps.progress / 100 or nil
  return status.finish({
    state = STATES[ps.state] or "unknown",
    file = file,
    jobId = file,
    progress = progress,
    leftEstimated = false,
    kind = "resin",
  })
end

M.probe = {
  port = 5000,
  path = "/api/print_status",
  match = function(code, body, headers)
    if code == 200 and type(body) == "table" and type(body.state) == "string" then
      return { hostname = nil }
    end
    return nil
  end,
}

return M
