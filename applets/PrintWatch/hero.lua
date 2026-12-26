-- Which printer is in the hero. Pure logic: the caller passes the clock.
--
-- st is a mutable table { pinned=, pinnedUntil=, current=, since= } kept by
-- the caller between calls.
local status = require("applets.PrintWatch.status")

local M = {}

M.ROTATE = 10   -- seconds each active printer stays in the hero
M.PIN = 30      -- seconds a tapped chip keeps its printer in the hero

-- Put id in the hero for M.PIN seconds from now.
function M.pin(st, id, now)
  st.pinned = id
  st.pinnedUntil = now + M.PIN
  st.current = id
  st.since = now
end

-- The device id for the hero, or nil when nothing is active and nothing is
-- pinned. Active printers (printing, paused, attention) take turns in list
-- order, M.ROTATE seconds each; a pin overrides the rotation until it ends.
-- isActive(id, status), optional, decides what counts as active (the
-- applet leaves out a printer that stopped answering, events.wantActive);
-- by default status.isActive of the state.
function M.pick(order, statuses, now, st, isActive)
  if st.pinned then
    if st.pinnedUntil and now < st.pinnedUntil then return st.pinned end
    st.pinned, st.pinnedUntil = nil, nil
  end

  local active, pos = {}, nil
  for _, id in ipairs(order) do
    local s = statuses[id]
    local on
    if isActive then on = s ~= nil and isActive(id, s) else on = s ~= nil and status.isActive(s.state) end
    if on then
      active[#active + 1] = id
      if id == st.current then pos = #active end
    end
  end
  if #active == 0 then
    st.current, st.since = nil, nil
    return nil
  end

  if pos and st.since and now - st.since < M.ROTATE then return st.current end

  local nextId
  if pos then
    nextId = active[pos % #active + 1]
  else
    -- the current printer stopped (or there was none): the first active one
    -- after its place in the list, wrapping around
    local seen = st.current == nil
    for _, id in ipairs(order) do
      if seen then
        for _, a in ipairs(active) do
          if a == id then nextId = id; break end
        end
        if nextId then break end
      elseif id == st.current then
        seen = true
      end
    end
    nextId = nextId or active[1]
  end
  st.current, st.since = nextId, now
  return nextId
end

return M
