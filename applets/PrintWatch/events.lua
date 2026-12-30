-- End-of-print event rules. Pure logic: no UI, no clock access except through
-- the `now` values the caller passes in.
local status = require("applets.PrintWatch.status")
local fmt = require("applets.PrintWatch.touchkit_fmt")

local M = {}

M.SEVERITY = { failed = 1, lost = 2, attention = 3, done = 4, cancelled = 5 }

local LOST_AFTER = 60        -- seconds of failed polls before "lost"
M.LOST_AFTER = LOST_AFTER
local CANCEL_TTL = 600       -- seconds a cancelled event stays open
local DISMISSED_MAX = 50
local DEFAULT_QUIET_START, DEFAULT_QUIET_END = 22, 8

local REPRINT_KINDS = { "done", "failed", "cancelled", "lost", "attention" }

local Events = {}
Events.__index = Events

function M.new(store)
  store.last = store.last or {}
  store.dismissed = store.dismissed or {}
  store.dismissedOrder = store.dismissedOrder or {}
  store.open = store.open or {}
  return setmetatable({ store = store, changed = false }, Events)
end

local function isOpen(self, id)
  for _, e in ipairs(self.store.open) do
    if e.id == id then return true end
  end
  return false
end

local function remember(self, id)
  local st = self.store
  if not st.dismissed[id] then
    st.dismissed[id] = true
    table.insert(st.dismissedOrder, id)
  end
  while #st.dismissedOrder > DISMISSED_MAX do
    local old = table.remove(st.dismissedOrder, 1)
    st.dismissed[old] = nil
  end
end

local function forget(self, id)
  local st = self.store
  if not st.dismissed[id] then return end
  st.dismissed[id] = nil
  for i, v in ipairs(st.dismissedOrder) do
    if v == id then table.remove(st.dismissedOrder, i); break end
  end
  self.changed = true
end

local function raise(self, out, deviceId, jobId, kind, message, now)
  local id = deviceId .. "|" .. (jobId or "") .. "|" .. kind
  if self.store.dismissed[id] or isOpen(self, id) then return end
  local e = { id = id, device = deviceId, kind = kind, message = message, at = now, jobId = jobId }
  table.insert(self.store.open, e)
  table.insert(out, e)
  self.changed = true
end

local function closeWhere(self, pred, record)
  local open = self.store.open
  local i = 1
  while i <= #open do
    if pred(open[i]) then
      if record then remember(self, open[i].id) end
      table.remove(open, i)
      self.changed = true
    else
      i = i + 1
    end
  end
end

-- `last` is always kept current in memory, but `changed` (the caller's cue to
-- save settings) is only set on state/jobId changes and 0.99 progress crossings.
-- The caller resets `ev.changed = false` after saving.
local function setLast(self, deviceId, st)
  local old = self.store.last[deviceId]
  local significant = true
  if old and old.state == st.state and old.jobId == st.jobId then
    local was = (old.progress or 0) >= 0.99
    local now = (st.progress or 0) >= 0.99
    significant = was ~= now
  end
  self.store.last[deviceId] = { state = st.state, jobId = st.jobId, progress = st.progress }
  if significant then self.changed = true end
end

function Events:observe(deviceId, st, now, unreachableFor, touchOnline)
  local out = {}
  local prev = self.store.last[deviceId]

  if st == nil then
    if prev and status.isActive(prev.state) and (unreachableFor or 0) >= LOST_AFTER and touchOnline then
      raise(self, out, deviceId, prev.jobId, "lost", nil, now)
    end
    return out
  end

  -- What is stored below (job ids, event ids, messages) goes into the
  -- settings file: one line only.
  st = { state = st.state, progress = st.progress,
         jobId = fmt.oneLine(st.jobId), message = fmt.oneLine(st.message) }

  -- Device answered (including "unknown"): a lost event for it is over unless
  -- it is in error. Not recorded as dismissed, so a new outage raises again.
  if st.state ~= "error" then
    closeWhere(self, function(e) return e.device == deviceId and e.kind == "lost" end, false)
    if prev then forget(self, deviceId .. "|" .. (prev.jobId or "") .. "|lost") end
    if st.jobId then forget(self, deviceId .. "|" .. st.jobId .. "|lost") end
  end

  -- Reachable but unreadable: no state change, no event (R8).
  if st.state == "unknown" then return out end

  -- A new print starts (the device was not active before): a reprint of the
  -- same file has the same jobId on Mariner and OctoPrint, so its events
  -- must be able to raise again, and an open done or cancelled screen from
  -- the last print is over.
  if status.isActive(st.state) and not (prev and status.isActive(prev.state)) then
    for _, kind in ipairs(REPRINT_KINDS) do
      forget(self, deviceId .. "|" .. (st.jobId or "") .. "|" .. kind)
    end
    closeWhere(self, function(e)
      return e.device == deviceId and (e.kind == "done" or e.kind == "cancelled")
    end, false)
  end

  -- Printing again: a later attention in the same job may raise again.
  if st.state == "printing" then
    forget(self, deviceId .. "|" .. (st.jobId or "") .. "|attention")
  end

  -- A done event closes when the device starts a different job.
  if status.isActive(st.state) then
    closeWhere(self, function(e)
      return e.device == deviceId and e.kind == "done" and e.jobId ~= st.jobId
    end, false)
  end

  if prev and status.isActive(prev.state) then
    local jobId = st.jobId or prev.jobId
    local s = st.state
    if s == "complete" then
      raise(self, out, deviceId, jobId, "done", nil, now)
    elseif s == "error" then
      raise(self, out, deviceId, jobId, "failed", st.message, now)
    elseif s == "cancelled" then
      raise(self, out, deviceId, jobId, "cancelled", st.message, now)
    elseif s == "attention" and prev.state ~= "attention" then
      raise(self, out, deviceId, jobId, "attention", st.message, now)
    elseif s == "idle" then
      if (prev.progress or 0) >= 0.99 then
        raise(self, out, deviceId, jobId, "done", nil, now)
      else
        raise(self, out, deviceId, jobId, "cancelled", nil, now)
      end
    end
  end

  setLast(self, deviceId, st)
  return out
end

-- Whether a printer still counts as active for the idle-screen takeover,
-- the hero and fast polling. A printer that stops answering keeps its last
-- Status (state "printing"), so: active only while it answers, or for the
-- first LOST_AFTER seconds without a reply, or while its lost event is open.
--   s                Status (with reachable = false after a failed poll)
--   unreachableSecs  seconds since the last reply (0 while it answers)
--   lostOpen         a lost event for this printer is open
function M.wantActive(s, unreachableSecs, lostOpen)
  if type(s) ~= "table" or not status.isActive(s.state) then return false end
  if s.reachable ~= false then return true end
  if (unreachableSecs or 0) < LOST_AFTER then return true end
  return lostOpen == true
end

function Events:lostOpen(deviceId)
  for _, e in ipairs(self.store.open) do
    if e.device == deviceId and e.kind == "lost" then return true end
  end
  return false
end

function Events:active()
  local list = {}
  for i, e in ipairs(self.store.open) do list[i] = e end
  table.sort(list, function(a, b)
    local sa, sb = M.SEVERITY[a.kind] or 99, M.SEVERITY[b.kind] or 99
    if sa ~= sb then return sa < sb end
    if a.at ~= b.at then return a.at < b.at end
    return a.id < b.id
  end)
  return list
end

function Events:dismiss(eventId)
  closeWhere(self, function(e) return e.id == eventId end, false)
  remember(self, eventId)
  self.changed = true
end

-- A printer removed from the list: close its open events (not recorded as
-- dismissed) and forget its last state, so adding it back starts clean.
function Events:forgetDevice(deviceId)
  closeWhere(self, function(e) return e.device == deviceId end, false)
  if self.store.last[deviceId] then
    self.store.last[deviceId] = nil
    self.changed = true
  end
end

-- Before NTP sets the clock at boot, os.time() is near 1970. Times from then
-- are not real: quiet hours apply (R36b) and events get re-stamped later.
local VALID_YEAR = 2010

function M.clockValid(now)
  if type(now) ~= "number" then return false end
  local t = os.date("*t", now)
  return t ~= nil and t.year >= VALID_YEAR
end

-- Once the clock is valid, events raised before that get `now` as their
-- time; a lost event's `since` keeps its offset from `at`.
function Events:restamp(now)
  if not M.clockValid(now) then return end
  for _, e in ipairs(self.store.open) do
    if type(e.at) == "number" and not M.clockValid(e.at) then
      if type(e.since) == "number" then e.since = now - (e.at - e.since) end
      e.at = now
      self.changed = true
    end
  end
end

function Events:tick(now)
  self:restamp(now)
  closeWhere(self, function(e)
    return e.kind == "cancelled" and now - e.at >= CANCEL_TTL
  end, false)
end

function M.quiet(now, startHour, endHour)
  startHour = startHour or DEFAULT_QUIET_START
  endHour = endHour or DEFAULT_QUIET_END
  -- no valid clock yet: quiet (no sound, no Done wake), R36b
  if not M.clockValid(now) then return true end
  local t = os.date("*t", now)
  local h = t.hour
  if startHour == endHour then return false end
  if startHour < endHour then return h >= startHour and h < endHour end
  return h >= startHour or h < endHour
end

-- How an open event reaches the screen. "any": over any screen at once
-- (failed, lost, attention: urgent). "screensaver": done waits for a
-- screensaver to start (any mode), then shows over it as a screensaver
-- window, so it never keeps a screen in use lit. "idle": cancelled shows
-- only with the idle-screen takeover (stopped or standby screensaver).
function M.showOver(kind)
  if kind == "done" then return "screensaver" end
  if kind == "cancelled" then return "idle" end
  return "any"
end

function M.shouldSound(kind, now, startHour, endHour)
  if kind == "cancelled" then return false end
  return not M.quiet(now, startHour, endHour)
end

function M.shouldWake(kind, now, startHour, endHour)
  if kind == "cancelled" then return false end
  if kind == "done" and M.quiet(now, startHour, endHour) then return false end
  return true
end

return M
