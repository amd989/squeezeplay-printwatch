-- Screensaver takeover: when an applet's own view should replace the idle
-- screen. decide is pure; ssState asks the stock ScreenSavers applet.
--
--   takeover.decide{ ssActive=, mode=, wantView=, viewShown=, eventOpen=,
--                    ssEventOpen= }
--     -> "show" | "hide" | "none"
--   ssActive    a screensaver is up (ScreenSavers' isScreensaverActive)
--   mode        "whenStopped" | "whenOff" | "whenPlaying" | nil
--   wantView    the applet has something to show on the idle screen
--   viewShown   the takeover's own view is up
--   eventOpen   an urgent alert that covers any screen is open
--   ssEventOpen an alert that waits for a screensaver (any mode) is open:
--               it does not cover a screen in use, so it never keeps the
--               screen lit or holds the screensaver off
--
-- "show" when an urgent alert is open; or when a screensaver is up and an
-- alert waits for one; or when a screensaver is up, the mode is not
-- whenPlaying (Now Playing stays while music plays) and the applet wants
-- the view. "hide" when the view is up and nothing above holds. Else "none".
local M = {}

function M.decide(o)
  o = o or {}
  if o.eventOpen then return "show" end
  if o.ssActive and o.ssEventOpen then return "show" end
  if o.ssActive and o.mode ~= "whenPlaying" and o.wantView then return "show" end
  if o.viewShown then return "hide" end
  return "none"
end

-- A view that another window covers is replaced by a new one on top only
-- when every opaque window above it is a screensaver (the owner's clock or
-- blank screen came up over it). Anything else on top (the standby
-- "power on" overlay, an alarm, a popup) stays on top.
--   above: the windows above the view, top first,
--          { { screensaver = bool, transparent = bool }, ... }
function M.replaceCovered(above)
  local covered = false
  for _, w in ipairs(above or {}) do
    if not w.transparent then
      if not w.screensaver then return false end
      covered = true
    end
  end
  return covered
end

-- After a wake lit a dark (standby) screen: true when the screen should go
-- dark again, because none of the events that woke it is open any more
-- while the takeover view stays up over the screensaver.
--   woke     set of event ids that lit the dark screen
--   open     set of the open event ids
--   viewUp   the takeover's view is still on the window stack
--   ssActive a screensaver is still up under it
function M.restoreDark(o)
  o = o or {}
  if not (o.viewUp and o.ssActive) then return false end
  local any = false
  for id in pairs(o.woke or {}) do
    if o.open and o.open[id] then return false end
    any = true
  end
  return any
end

-- active, mode from the stock ScreenSavers applet (jive only).
function M.ssState()
  local am = _G.appletManager
  if not am then return false, nil end
  local active = am:callService("isScreensaverActive") == true
  local ss = am:getAppletInstance("ScreenSavers")
  local mode = ss and ss._getMode and ss:_getMode() or nil
  return active, mode
end

return M
