-- Per-device poll scheduler. Pure: the caller supplies `now` everywhere.
local M = {}
M.__index = M

function M.new(opts)
  return setmetatable({ intervalFor = opts.intervalFor, order = {}, st = {} }, M)
end

function M:add(id, now)
  if self.st[id] then return end
  if type(now) ~= "number" then error("poller.add: now required") end
  self.st[id] = { inflight = false, startedAt = nil, lastDone = nil,
                  lastOk = now, ok = false }
  self.order[#self.order + 1] = id
end

function M:remove(id)
  self.st[id] = nil
  for i, v in ipairs(self.order) do
    if v == id then table.remove(self.order, i); break end
  end
end

function M:due(now)
  local out = {}
  for _, id in ipairs(self.order) do
    local s = self.st[id]
    if not s.inflight
        and (s.lastDone == nil or now - s.lastDone >= self.intervalFor(id)) then
      s.inflight = true
      s.startedAt = now
      out[#out + 1] = id
    end
  end
  return out
end

function M:done(id, ok, now)
  local s = self.st[id]
  if not s then return end
  s.inflight = false
  s.lastDone = now
  s.ok = ok and true or false
  if ok then s.lastOk = now end
end

function M:unreachableFor(id, now)
  local s = self.st[id]
  if not s or s.ok then return 0 end
  return now - s.lastOk
end

-- Clear in-flight flags older than timeout; counts as a failure.
function M:expire(now, timeout)
  for _, s in pairs(self.st) do
    if s.inflight and now - s.startedAt >= timeout then
      s.inflight = false
      s.ok = false
      s.lastDone = s.startedAt
    end
  end
end

return M
