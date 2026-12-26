-- LAN scan state machine. Pure: network I/O goes through the injected
-- `request(host, port, path, cb)`, which calls cb(code, body, headers) on any
-- HTTP answer or cb(nil, reason) on failure ("timeout" or another string).
local M = {}
M.__index = M

-- Hosts a.b.c.1 .. a.b.c.254 on the subnet of selfIp, without selfIp.
function M.hosts(selfIp)
  local out = {}
  local prefix = selfIp and selfIp:match("^(%d+%.%d+%.%d+)%.%d+$")
  if not prefix then return out end
  for i = 1, 254 do
    local h = prefix .. "." .. i
    if h ~= selfIp then out[#out + 1] = h end
  end
  return out
end

function M.new(opts)
  return setmetatable({
    hosts = opts.hosts or {},
    probes = opts.probes or {},
    concurrency = opts.concurrency or 12,
    request = opts.request,
    started = false, done = false, cancelled = false,
  }, M)
end

function M:start(onFound, onProgress, onDone)
  if self.started then return end
  self.started = true
  local hosts, probes = self.hosts, self.probes
  local total = #hosts
  local inflight, finished, nextFresh = 0, 0, 1
  local ready = {}          -- started hosts waiting for their next probe
  local pumping = false
  local scan = self

  local function finishScan()
    if scan.done then return end
    scan.done = true
    if onDone then onDone() end
  end

  local function finishHost()
    finished = finished + 1
    if onProgress then onProgress(finished, total) end
    if finished >= total then finishScan() end
  end

  -- Next probe not skipped for this host, or nil when none is left.
  local function advance(h)
    while h.pi <= #probes do
      local p = probes[h.pi]
      if not h.skip[p.type] then return p end
      h.pi = h.pi + 1
    end
    return nil
  end

  local pump

  local function launch(h, p)
    inflight = inflight + 1
    local answered = false
    scan.request(h.host, p.port, p.path, function(code, body, headers)
      if answered then return end
      answered = true
      inflight = inflight - 1
      if scan.cancelled then return end
      local first = h.first
      h.first = false
      h.pi = h.pi + 1
      if code then
        local ok, res = pcall(p.match, code, body, headers)
        if ok and type(res) == "table" then
          h.skip[p.type] = true
          if onFound then
            onFound({ type = p.type, host = h.host, port = p.port, hostname = res.hostname })
          end
        end
      elseif first and body == "timeout" then
        h.pi = #probes + 1
      end
      if scan.cancelled then return end
      if advance(h) then
        ready[#ready + 1] = h
      else
        finishHost()
      end
      pump()
    end)
  end

  pump = function()
    if pumping then return end
    pumping = true
    while not scan.cancelled and not scan.done and inflight < scan.concurrency do
      local h
      if #ready > 0 then
        h = table.remove(ready, 1)
      elseif nextFresh <= total then
        h = { host = hosts[nextFresh], pi = 1, skip = {}, first = true }
        nextFresh = nextFresh + 1
        if not advance(h) then
          finishHost()
          h = nil
        end
      else
        break
      end
      if h then launch(h, probes[h.pi]) end
    end
    pumping = false
  end

  self.cancelHook = function()
    scan.cancelled = true
    finishScan()
  end

  if total == 0 then finishScan() else pump() end
end

function M:cancel()
  if self.cancelled or self.done then return end
  self.cancelled = true
  if self.cancelHook then self.cancelHook() else self.done = true end
end

return M
