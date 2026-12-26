-- PrintWatch applet: polls the configured printers in the background, feeds
-- the event rules and keeps the latest Status per printer.
--
-- State other code builds on:
--   self.statuses[id]  latest Status per device id, plus:
--                        reachable  false while the last poll got no HTTP reply
--                        error      transport error of that failed poll
--                        at         os.time() of the last reply
--                      a failed poll keeps the previous fields (a blip does not
--                      blank the display), or is a bare "unknown" Status.
--   self.lastGood[id]  last Status whose state is not "unknown": the backends'
--                      `prev` and the base of intervalFor (seeded from the
--                      persisted events.last at boot).
--   self.ev            events instance over settings.events.
--   self.devices       settings.printers (list order = strip order).
--   self.view          the printer view (view.lua) while its window is on
--                      the window stack; self.viewOwner is "menu" (opened
--                      from Home) or "takeover" (opened by _takeover). Only
--                      while it is the top window (view:isShown()) do all
--                      printers poll at 5 s and the view re-render.
--   self.pendingAlerts events raised by polls since the last tick: their
--                      sound and wake run once, in _takeover.
--   self.heroSt        hero rotation and pin state (hero.lua), on the
--                      monotonic clock.
--
-- Debug hooks (settings.debug only), checked every tick: creating
-- /tmp/printwatch.open or /tmp/printwatch.close opens or closes the view,
-- /tmp/printwatch.shot saves the top window to /tmp/printwatch.bmp (the
-- stock Screenshot applet's drawing path), /tmp/printwatch.tap holding
-- "x y" hands that point to the open view's tap handler (chip pin, strip
-- page, dismiss, close), /tmp/printwatch.cmd runs one fixed command (see
-- _debugCommand). Each file is deleted when seen.
-- With debug on, view.lua is reloaded each time the view opens.
-- "set ..." commands drive Settings > Printers (settingsui.debugCommand).
--
-- Settings > Printers (settingsui.lua) changes the device list only through
-- addDevice, removeDevice, renameDevice, moveDevice and
-- setDeviceCredentials here, which keep byId, the poller, the statuses and
-- the events in step and save the settings.
--
-- Takeover (each tick, touchkit.takeover): with a screensaver up in the
-- stopped or standby mode and a printer printing, the view replaces the
-- screensaver (registered with ScreenSavers:screensaverWindow, so it closes
-- like one). An urgent alert (failed, lost, attention) shows the view over
-- any screen. A Done waits until a screensaver starts (any mode), then
-- shows over it the same way, so it never keeps a screen in use lit.
-- A tap dismisses the top event; with none open it closes
-- the view like a screensaver. New events play their sound (outside quiet
-- hours) and wake the backlight (events.shouldWake); a screen that was dark
-- stays dark otherwise.

local ipairs, next, pairs, pcall, tonumber, tostring, type = ipairs, next, pairs, pcall, tonumber, tostring, type
local package, require = package, require

local oo            = require("loop.simple")
local io            = require("io")
local os            = require("os")
local math          = require("math")
local string        = require("string")
local table         = require("table")
local json          = require("json")

local Applet        = require("jive.Applet")
local System        = require("jive.System")
local Framework     = require("jive.ui.Framework")
local Surface       = require("jive.ui.Surface")
local Timer         = require("jive.ui.Timer")
local Window        = require("jive.ui.Window")

local http          = require("applets.PrintWatch.touchkit.http")
local poller        = require("applets.PrintWatch.touchkit.poller")
local netstate      = require("applets.PrintWatch.touchkit.netstate")
local devicesUtil   = require("applets.PrintWatch.touchkit.devices")
local fmt           = require("applets.PrintWatch.touchkit.fmt")
local takeover      = require("applets.PrintWatch.touchkit.takeover")
local setup         = require("applets.PrintWatch.setup")

local status        = require("applets.PrintWatch.status")
local events        = require("applets.PrintWatch.events")
local hero          = require("applets.PrintWatch.hero")

local JIVE_LAYER_ALL = jive.ui.JIVE_LAYER_ALL
local jiveMain       = jiveMain
local appletManager  = appletManager

local BACKENDS = {
	moonraker = require("applets.PrintWatch.backends.moonraker"),
	prusalink = require("applets.PrintWatch.backends.prusalink"),
	octoprint = require("applets.PrintWatch.backends.octoprint"),
	mariner   = require("applets.PrintWatch.backends.mariner"),
}


module(..., Framework.constants)
oo.class(_M, Applet)


local FAST, SLOW = 5, 30      -- poll intervals, seconds
local HTTP_TIMEOUT = 5        -- seconds per request
local POLL_EXPIRE = 60        -- safety net for a poll that never finished
local LOG = "/tmp/printwatch.log"
local LOG_MAX = 512 * 1024    -- then rotate to printwatch.log.1
local VIEW = "applets.PrintWatch.view"
local SETTINGS_UI = "applets.PrintWatch.settingsui"
local MAX_BRIGHTNESS = 100    -- SqueezeboxFab4 setBrightness scale
local REPLACE_EVERY = 10      -- seconds between raising or replacing a covered view

-- sound per event kind; cancelled has none
local SOUND_FOR = { done = "PW_DONE", attention = "PW_ATTENTION", failed = "PW_FAILED", lost = "PW_FAILED" }
local SOUND_FILES = { PW_DONE = "done.wav", PW_ATTENTION = "attention.wav", PW_FAILED = "failed.wav" }


-- io-based reader for netstate: nil on any error (carrier on an
-- admin-down interface fails to read).
local function readFile(path)
	local ok, s = pcall(function()
		local f = io.open(path, "r")
		if not f then return nil end
		local s = f:read("*a")
		f:close()
		return s
	end)
	if ok and type(s) == "string" then return s end
	return nil
end


local function oneLine(s)
	return (string.gsub(tostring(s), "%s+", " "))
end


-- first error text among the responses, for an "unknown" Status
local function firstError(responses)
	for _, r in pairs(responses) do
		if type(r) == "table" and type(r.err) == "string" then return r.err end
	end
	return nil
end


function init(self)
	local settings = self:getSettings()
	settings.printers = settings.printers or {}
	settings.events = settings.events or {}

	self.devices = settings.printers
	self.byId = {}
	self.statuses = {}
	self.lastGood = {}
	self.heroSt = {}
	self.pendingAlerts = {}
	self.wokeIds = {}             -- events whose wake lit a dark screen
	self.rateMemo = {}            -- status.rateEstimate state per device

	self.ev = events.new(settings.events)
	for id, last in pairs(settings.events.last) do
		self.lastGood[id] = { state = last.state, jobId = last.jobId, progress = last.progress }
	end

	self.poller = poller.new({ intervalFor = function(id) return self:intervalFor(id) end })
	local t = self:_mono()
	for _, dev in ipairs(self.devices) do
		dev.id = dev.id or devicesUtil.idFor(dev.type, dev.host, dev.port)
		self.byId[dev.id] = dev
		if BACKENDS[dev.type] then
			self.poller:add(dev.id, t)
		else
			self:_log("skip " .. tostring(dev.id) .. ": unknown type")
		end
	end
	self:_log("start: " .. #self.devices .. " printers")
	self:_loadSounds()

	self.timer = Timer(1000, function() self:_tick() end)
	self.timer:start()
end


-- resident: never freed, polling keeps running
function free(self)
	return false
end


-- Seconds from a monotonic clock: Framework ticks (ms), wrap-safe. Not
-- os.time(), which jumps when NTP sets the clock after boot.
function _mono(self)
	local ticks = Framework:getTicks()
	local d = ticks - (self.lastTicks or ticks)
	if d < 0 then d = d + 4294967296 end
	self.lastTicks = ticks
	self.monoMs = (self.monoMs or 0) + d
	if self.monoMs >= 1000 then
		local whole = math.floor(self.monoMs / 1000)
		self.monoS = (self.monoS or 0) + whole
		self.monoMs = self.monoMs - whole * 1000
	end
	return self.monoS or 0
end


-- A printer that stopped answering mid-print polls fast only until lost
-- contact (events.LOST_AFTER), then at the slow rate until it answers.
function intervalFor(self, id)
	if self:_viewOnScreen() then return FAST end
	local g = self.lastGood[id]
	if g and status.isActive(g.state)
			and self.poller:unreachableFor(id, self:_mono()) < events.LOST_AFTER then
		return FAST
	end
	return SLOW
end


-- The printer counts as active for the takeover and the hero
-- (events.wantActive): its Status is active and it answers, or it stopped
-- answering less than LOST_AFTER ago, or its lost event is open. Without
-- this, a printer switched off mid-print would keep "printing" for good.
function _isActive(self, id, s)
	s = s or self.statuses[id]
	return events.wantActive(s, self.poller:unreachableFor(id, self:_mono()), self.ev:lostOpen(id))
end


function _tick(self)
	local t = self:_mono()
	-- while a scan runs, log each tick's spacing (the UI must stay responsive)
	local ticks = Framework:getTicks()
	if self.setupUi and self.setupUi:scanning() then
		self:_log(string.format("scan tick: %d ms since last tick, %s hosts done",
			ticks - (self.tickTicks or ticks), tostring(self.setupUi.progress or 0)))
	end
	self.tickTicks = ticks
	self.poller:expire(t, POLL_EXPIRE)
	self.ev:tick(os.time())

	-- No requests while the Touch itself is offline (every one would fail
	-- with "Network is unreachable"). Back online, restart each device's
	-- unreachable clock so the offline time never counts toward lost contact.
	if self:_online(t) then
		if self.offline then
			self.offline = false
			self:_log("touch online: polling resumed")
			for _, dev in ipairs(self.devices) do
				if BACKENDS[dev.type] then
					self.poller:remove(dev.id)
					self.poller:add(dev.id, t)
				end
			end
		end
		for _, id in ipairs(self.poller:due(t)) do
			-- a malformed device must not stop the tick or stay in flight
			local ok, err = pcall(self._poll, self, self.byId[id], t)
			if not ok then
				self.poller:done(id, false, t)
				self:_log("poll " .. tostring(id) .. " error: " .. oneLine(err))
			end
		end
	elseif not self.offline then
		self.offline = true
		self:_log("touch offline: polling paused")
	end

	if self.ev.changed then
		self.ev.changed = false
		self:storeSettings()
	end

	if self:getSettings().debug then self:_debugHooks() end
	self:_takeover()
	if self:_viewOnScreen() then self:_refreshView() end
end


-- The Touch's own network state. With debug on, the "offline <s>" command
-- makes it read offline for a while (R34): polling pauses and the strip
-- shows "Touch offline", exactly as on a real Wi-Fi drop, without touching
-- the network. Inert when debug is off.
function _online(self, t)
	if netstate.simulatedOffline(self:getSettings().debug, self.simOfflineUntil, t) then
		return false
	end
	return netstate.online(readFile)
end


function _debugHooks(self)
	if os.remove("/tmp/printwatch.open") then
		self:_log("debug: open view")
		self:openView()
	end
	if os.remove("/tmp/printwatch.close") then
		self:_log("debug: close view")
		self:closeView()
	end
	local tap = readFile("/tmp/printwatch.tap")
	if tap and os.remove("/tmp/printwatch.tap") then
		local x, y = string.match(tap, "(%d+)%s+(%d+)")
		self:_log("debug: tap " .. tostring(x) .. "," .. tostring(y))
		if x and self.view then self.view:_tap(tonumber(x), tonumber(y)) end
	end
	local cmd = readFile("/tmp/printwatch.cmd")
	if cmd and os.remove("/tmp/printwatch.cmd") then
		self:_debugCommand(oneLine(cmd))
	end
	if os.remove("/tmp/printwatch.shot") then
		local ok, err = pcall(self._screenshot, self, "/tmp/printwatch.bmp")
		self:_log("debug: screenshot " .. (ok and "/tmp/printwatch.bmp" or oneLine(err)))
	end
end


-- /tmp/printwatch.cmd, one fixed command per file (device checks without a
-- finger). Settings changed here are kept in memory only.
--   state                      log screensaver, power and backlight state
--   ss activate|deactivate     the ScreenSavers services
--   ss set <mode> <key>        screensaver for a mode, e.g. whenOff
--                              BlankScreen:openScreensaver
--   ss timeout <ms>            screensaver delay
--   power on|off               the stock soft power (standby) path
--   quiet <start> <end>|clear  quietStart/quietEnd hours
--   offline <s>|clear          read the Touch as offline for <s> seconds
--                              (polling pauses, "Touch offline"); the real
--                              network is not touched
--   tap chip <n>|elsewhere     the open view's own tap handler, at the
--                              centre of strip chip n or in the hero
--   set open                   Settings > Printers
--   set pick <text>            run (or tick) the first item of the top
--                              settings window containing <text>
--   set input [text]|clear     fill (or empty) the top text prompt, submit
--   set list|back|close        log the top window's items, close the top
--                              settings window, close them all
function _debugCommand(self, cmd)
	local w = {}
	for word in string.gmatch(cmd, "%S+") do w[#w + 1] = word end
	-- prompt text may be a password or API key: never logged here
	-- (settingsui logs non-secret input itself)
	if w[1] == "set" and w[2] == "input" and w[3] then
		self:_log("debug: cmd set input (text not logged)")
	else
		self:_log("debug: cmd " .. cmd)
	end
	local ss = appletManager:getAppletInstance("ScreenSavers")
	if w[1] == "state" then
		local active, mode = takeover.ssState()
		local top = Framework.windowStack[1]
		self:_log(string.format("state: ss=%s mode=%s current=%s ssWindows=%s power=%s "
			.. "brightness=%s view=%s owner=%s shown=%s top=%s settings=%s,%s,%s timeout=%s",
			tostring(active), tostring(mode), tostring(ss and ss.current),
			tostring(ss and ss.active and #ss.active), tostring(jiveMain:getSoftPowerState()),
			tostring(appletManager:callService("getBrightness")), tostring(self.view ~= nil),
			tostring(self.viewOwner), tostring(self:_viewOnScreen()),
			tostring(top and top:getWindowId() or top and top:getStyle()),
			tostring(ss and ss:getSettings().whenStopped), tostring(ss and ss:getSettings().whenOff),
			tostring(ss and ss:getSettings().whenPlaying), tostring(ss and ss:getSettings().timeout)))
	elseif w[1] == "ss" and w[2] == "activate" then
		appletManager:callService("activateScreensaver")
	elseif w[1] == "ss" and w[2] == "deactivate" then
		appletManager:callService("deactivateScreensaver")
	elseif w[1] == "ss" and w[2] == "set" and w[3] and w[4] and ss then
		ss:setScreenSaver(w[3], w[4])
	elseif w[1] == "ss" and w[2] == "timeout" and tonumber(w[3]) and ss then
		ss:setTimeout(tonumber(w[3]))
	elseif w[1] == "power" and (w[2] == "on" or w[2] == "off") then
		jiveMain:setSoftPowerState(w[2])
	elseif w[1] == "tap" and self.view then
		local x, y = 300, 100
		if w[2] == "chip" then
			local c = self.view.chips[tonumber(w[3]) or 0]
			if not c then return self:_log("debug: no chip " .. tostring(w[3])) end
			x, y = c.x + math.floor(c.w / 2), c.y + math.floor(c.h / 2)
		end
		self:_log("debug: tap view at " .. x .. "," .. y)
		self.view:_tap(x, y)
	elseif w[1] == "set" then
		if w[2] == "open" then
			self:openSettings()
		elseif self.setupUi then
			self.setupUi:debugCommand(w)
		else
			self:_log("debug: settings not open")
		end
	elseif w[1] == "offline" and (w[2] == "clear" or tonumber(w[2])) then
		local t = self:_mono()
		self.simOfflineUntil = w[2] ~= "clear" and t + tonumber(w[2]) or nil
		self:_log("debug: simulated offline " .. (self.simOfflineUntil and ("for " .. w[2] .. " s") or "cleared"))
	elseif w[1] == "quiet" then
		local settings = self:getSettings()
		settings.quietStart, settings.quietEnd = tonumber(w[2]), tonumber(w[3])
	else
		self:_log("debug: unknown cmd")
	end
end


-- Same drawing path as the stock Screenshot applet, saved as BMP.
function _screenshot(self, path)
	local sw, sh = Framework:getScreenSize()
	local window = Framework.windowStack[1]
	local srf = Surface:newRGB(sw, sh)
	Framework.getBackground():blit(srf, 0, 0, sw, sh)
	window:draw(srf, JIVE_LAYER_ALL)
	srf:saveBMP(path)
end


-- One backend request through http.request. cb(code, value): value is the
-- decoded JSON table for a 200, else { err = text, code = code }.
function _fetch(self, dev, r, cb)
	local headers = {}
	for k, v in pairs(r.headers or {}) do headers[k] = v end
	local o = { host = dev.host, port = dev.port, path = r.path,
	            headers = headers, timeout = HTTP_TIMEOUT }
	if r.auth == "digest" then
		o.auth = { type = "digest", user = dev.user, pass = dev.pass }
	end
	http.request(o, function(code, body, h, err)
		if code == 200 then
			local ok, v = pcall(json.decode, body)
			if ok and type(v) == "table" then
				return cb(code, v)
			end
			return cb(code, { err = "bad json", code = code })
		end
		cb(code, { err = err or ("http " .. tostring(code)), code = code })
	end)
end


-- Poll one device: phase 1 requests, then the optional followUp phase, then
-- normalize. Every path ends in _finishPoll exactly once.
function _poll(self, dev, t)
	local b = BACKENDS[dev.type]
	local prev = self.lastGood[dev.id]
	local responses, answered, failure = {}, false, nil
	local started = Framework:getTicks()

	local function finish(st)
		local ok, err = pcall(self._finishPoll, self, dev, b, st, answered, failure, started)
		if not ok then
			self.poller:done(dev.id, answered, self:_mono())
			self:_log("poll " .. tostring(dev.name) .. " finish error: " .. oneLine(err))
		end
	end

	local function issue(reqs, nextStep)
		local pending = #reqs
		if pending == 0 then return nextStep() end
		for _, r in ipairs(reqs) do
			self:_fetch(dev, r, function(code, value)
				responses[r.key] = value
				if code then
					answered = true
				elseif not failure then
					failure = value.err
				end
				pending = pending - 1
				if pending == 0 then nextStep() end
			end)
		end
	end

	local function normalize()
		if not answered then return finish(nil) end
		local ok, st = pcall(b.normalize, responses, dev, prev)
		if not ok or type(st) ~= "table" then
			st = { state = "unknown", kind = b.kind, message = "backend error: " .. oneLine(st) }
		end
		st = status.finish(st)
		-- progress but no time left (Mariner): estimate from the rate
		st = status.rateEstimate(self.rateMemo, dev.id, st, self:_mono())
		if st.state == "unknown" and not st.message then st.message = firstError(responses) end
		finish(st)
	end

	local ok, reqs = pcall(b.requests, dev, prev)
	if not ok or type(reqs) ~= "table" then
		answered = true
		return finish(status.finish({ state = "unknown", kind = b.kind,
			message = "backend error: " .. oneLine(reqs) }))
	end

	issue(reqs, function()
		local more
		if answered and b.followUp then
			local fok, res = pcall(b.followUp, responses, dev, prev)
			if fok and type(res) == "table" then more = res end
		end
		issue(more or {}, normalize)
	end)
end


function _finishPoll(self, dev, b, st, answered, failure, started)
	-- removed (or removed and added again) while this poll was in flight
	if self.byId[dev.id] ~= dev then return end
	local t = self:_mono()
	local now = os.time()
	self.poller:done(dev.id, answered, t)

	local unreachable = self.poller:unreachableFor(dev.id, t)
	local online = self:_online(t)
	local prevGood = self.lastGood[dev.id]
	local evs = self.ev:observe(dev.id, st, now, unreachable, online)
	for _, e in ipairs(evs) do
		-- the Done screen shows the total print time, also after the
		-- printer has gone back to idle
		if e.kind == "done" then
			local el = st and st.elapsed
			if not (type(el) == "number" and el > 0) then el = prevGood and prevGood.elapsed end
			e.total = el
		end
		-- Lost contact shows when the replies stopped, not when it was raised
		if e.kind == "lost" then e.since = now - (unreachable or 0) end
		self.pendingAlerts[#self.pendingAlerts + 1] = e
	end

	if st then
		st.reachable = true
		st.at = now
		self.statuses[dev.id] = st
		if st.state ~= "unknown" then self.lastGood[dev.id] = st end
	else
		local old = self.statuses[dev.id]
		local s = {}
		if old then
			for k, v in pairs(old) do s[k] = v end
		else
			s = status.finish({ state = "unknown", kind = b.kind })
		end
		s.reachable = false
		s.error = failure or "no reply"
		self.statuses[dev.id] = s
	end

	self:_logPoll(dev, self.statuses[dev.id], unreachable, online, Framework:getTicks() - started)
	for _, e in ipairs(evs) do
		self:_log(string.format("EVENT %s %s job=%s%s", tostring(dev.name), e.kind,
			tostring(e.jobId), e.message and (" msg=" .. oneLine(e.message)) or ""))
	end
end


-- one line describing a Status, shared by the log and the status list
function _describe(self, dev, s)
	local parts = { tostring(dev.name or dev.id) .. ":", s.state }
	if status.isActive(s.state) then
		if s.progress then parts[#parts + 1] = math.floor(s.progress * 100 + 0.5) .. "%" end
		local left = fmt.duration(s.left)
		if left then parts[#parts + 1] = (s.leftEstimated and "~" or "") .. left .. " left" end
	end
	if s.message then parts[#parts + 1] = "(" .. oneLine(s.message) .. ")" end
	if s.reachable == false then parts[#parts + 1] = "[offline: " .. tostring(s.error) .. "]" end
	return table.concat(parts, " ")
end


function _logPoll(self, dev, s, unreachable, online, ms)
	if not self:getSettings().debug then return end
	self:_log(string.format("poll %s unreachable=%ds online=%s %dms", self:_describe(dev, s),
		unreachable, tostring(online), ms))
end


function _log(self, line)
	if not self:getSettings().debug then return end
	local f = io.open(LOG, "a")
	if not f then return end
	f:write(os.date("%Y-%m-%d %H:%M:%S "), line, "\n")
	local size = f:seek("end")
	f:close()
	if size and size > LOG_MAX then os.rename(LOG, LOG .. ".1") end
end


-- The hero: rotation and pins from hero.pick; with nothing active and no
-- pin, the last hero stays (a finished print stays in view), else the first
-- printer in the list.
function _heroId(self)
	local order = {}
	for _, dev in ipairs(self.devices) do order[#order + 1] = dev.id end
	local id = hero.pick(order, self.statuses, self:_mono(), self.heroSt,
		function(i, s) return self:_isActive(i, s) end)
	if id then self.lastHero = id end
	if not (self.lastHero and self.byId[self.lastHero]) then self.lastHero = order[1] end
	return id or self.lastHero
end


function _refreshView(self)
	if self.view then
		local evs = self.ev:active()
		self.view:update(self:_heroId(), self.devices, self.statuses, evs[1], #evs)
	end
end


-- The view is the active window and the backlight is on (R30: a view kept
-- dark in standby polls and renders like a hidden one).
function _viewOnScreen(self)
	return self.view ~= nil and self.view:isShown() and not self:_screenDark()
end


function _viewClass(self)
	if self:getSettings().debug then package.loaded[VIEW] = nil end
	return require(VIEW)
end


-- Home menu "Printers": the hero and strip view, refreshed every tick while
-- shown. While it is shown all printers poll at 5 s.
function openPrinters(self)
	return self:openView()
end


function openView(self)
	if self.view and self.view:isShown() then return self.view end
	-- a view covered by another window is replaced by a new one on top
	if self.view then self.view:hide(Window.transitionNone) end
	local View = self:_viewClass()
	self.view, self.viewOwner = View(self), "menu"
	self:_refreshView()
	self.view:show()
	return self.view
end


function closeView(self)
	if self.view then self.view:hide() end
end


-- called by the view when its window is popped, however that happened
function viewClosed(self, v)
	self:_log("view closed (" .. tostring(v.asScreensaver and "screensaver" or "window") .. ")")
	if self.view == v then
		self.view, self.viewOwner = nil, nil
		-- whatever comes back on top sets the backlight itself
		self.wokeIds = {}
	end
	-- give the screensaver under the view back its own input rules
	-- (screensaverWindow keeps one set, the last registered window's)
	local saved = v.ssSaved
	if saved then
		v.ssSaved = nil
		local ss = appletManager:getAppletInstance("ScreenSavers")
		if ss and type(ss.active) == "table" and #ss.active > 0 then
			ss:_setSSAllowedActions(saved.scroll, saved.actions, saved.mouse)
		end
	end
end


-- A tap the view did not use for a chip. Returns false to let the tap go
-- on to the stock listeners (standby: the "power on" overlay).
function viewTapped(self, v)
	local top = self.ev:active()[1]
	-- a dark screen with an alert: the first tap only lights it, so the
	-- alert is seen before a tap can dismiss it. With no alert, the tap
	-- goes on to the stock standby overlay (it lights the screen for 5 s).
	if self:_screenDark() then
		if not top then return false end
		-- the owner is looking at the whole stack now
		for _, e in ipairs(self.ev.store.open) do self.wokeIds[e.id] = true end
		self:wakeScreen()
		return true
	end
	if top then
		self:_log("dismiss " .. tostring(top.id))
		self.ev:dismiss(top.id)
		self.ev.changed = false
		self:storeSettings()
		self:_takeover()
		if self.view then self:_refreshView() end
		return true
	end
	if v.asScreensaver then
		local ss = appletManager:getAppletInstance("ScreenSavers")
		if ss and not ss:isSoftPowerOn() then return false end
		self:_log("tap: close like a screensaver")
		appletManager:callService("deactivateScreensaver")
		return true
	end
	v:hide()
	return true
end


-- Request headers the device's backend sends with every GET (OctoPrint
-- X-Api-Key), for thumbnails.
function headersFor(self, dev)
	local b = dev and BACKENDS[dev.type]
	if b and b.headers then return b.headers(dev) end
	return nil
end


function _loadSounds(self)
	for name, file in pairs(SOUND_FILES) do
		local path = System:findFile("applets/PrintWatch/sounds/" .. file)
		local ok, err = path and pcall(Framework.loadSound, Framework, name, path, 1)
		if ok then
			Framework:enableSound(name, true)
		else
			self:_log("sound " .. name .. " not loaded: " .. oneLine(err or "file missing"))
		end
	end
end


-- Something for the idle screen: a printer printing (paused counts; one
-- that stopped answering only as _isActive allows), or a cancelled screen
-- still open.
function _wantView(self)
	for _, dev in ipairs(self.devices) do
		if self:_isActive(dev.id) then return true end
	end
	for _, e in ipairs(self.ev.store.open) do
		if e.kind == "cancelled" then return true end
	end
	return false
end


-- An open event that reaches the screen this way (events.showOver):
-- "any" covers any screen at once (failed, lost, attention); "screensaver"
-- (done) waits for a screensaver and shows over it as a screensaver window,
-- so a Done never keeps a screen in use lit or holds the screensaver off.
function _openShowing(self, how)
	for _, e in ipairs(self.ev.store.open) do
		if events.showOver(e.kind) == how then return true end
	end
	return false
end


function _screenDark(self)
	local b = appletManager:callService("getBrightness")
	return b == 0
end


-- Light the backlight (R29): "on" restores SqueezeboxFab4's last level
-- (brightPrev, never 0), the way BlankScreen and the standby overlay do;
-- only if it still reads 0, a numeric level. SqueezeboxFab4's automatic
-- control then sets its own level, as after a touch. The view is brought
-- up to date first: while dark it was not rendered (R30).
function wakeScreen(self)
	if self.view then self:_refreshView() end
	appletManager:callService("setBrightness", "on")
	local how = "on"
	if self:_screenDark() then
		appletManager:callService("setBrightness", MAX_BRIGHTNESS)
		how = tostring(MAX_BRIGHTNESS)
	end
	self:_log("wake: setBrightness " .. how)
end


-- Sound and wake for the events raised since the last tick. One sound per
-- tick, for the most severe new event. Returns the events that should
-- light the screen (empty when none).
function _alert(self, alerts)
	local wakers = {}
	if #alerts == 0 then return wakers end
	local settings = self:getSettings()
	local qs, qe = settings.quietStart, settings.quietEnd
	local now = os.time()
	local loud
	for _, e in ipairs(alerts) do
		if SOUND_FOR[e.kind] and events.shouldSound(e.kind, now, qs, qe) then
			if not loud or events.SEVERITY[e.kind] < events.SEVERITY[loud.kind] then loud = e end
		end
		if events.shouldWake(e.kind, now, qs, qe) then wakers[#wakers + 1] = e end
	end
	if loud then
		Framework:playSound(SOUND_FOR[loud.kind])
		self:_log("sound " .. SOUND_FOR[loud.kind] .. " for " .. loud.kind .. " " .. tostring(loud.device))
	else
		self:_log("no sound for " .. alerts[1].kind .. (events.quiet(now, qs, qe) and " (quiet hours)" or ""))
	end
	if #wakers == 0 then self:_log("no wake for " .. alerts[1].kind) end
	return wakers
end


-- Show or hide the view for the idle screen and open alerts, then play the
-- new events' sound and wake the screen.
function _takeover(self)
	local alerts = self.pendingAlerts
	self.pendingAlerts = {}

	local ssActive, mode = takeover.ssState()
	local d = takeover.decide({
		ssActive = ssActive, mode = mode, wantView = self:_wantView(),
		viewShown = self.view ~= nil and self.viewOwner == "takeover",
		eventOpen = self:_openShowing("any"),
		ssEventOpen = self:_openShowing("screensaver"),
	})
	local key = d .. " ss=" .. tostring(ssActive) .. " mode=" .. tostring(mode)
	if key ~= self.lastTakeover then
		self.lastTakeover = key
		self:_log("takeover: " .. key)
	end

	local wasDark = self:_screenDark()
	if d == "show" then
		self:_showTakeover(ssActive)
	elseif d == "hide" and self.view then
		self:_log("takeover: hide view")
		self.view:hide(Window.transitionNone)
		if ssActive then self:_restartScreensaverIfNone() end
	end

	local wakers = self:_alert(alerts)
	if #wakers > 0 then
		-- remember what lit a dark screen (or keeps it lit), to go dark
		-- again once those events are gone
		if wasDark or next(self.wokeIds) then
			for _, e in ipairs(wakers) do self.wokeIds[e.id] = true end
		end
		self:wakeScreen()
	elseif wasDark and not self:_screenDark() and not next(self.wokeIds) then
		-- pushing or raising the view over a blank screensaver lit the
		-- backlight; nothing open asked for that (with waking events still
		-- open, a blank screensaver that came up over the alert does not
		-- keep it dark)
		appletManager:callService("setBrightness", "off")
		self:_log("takeover: kept the screen dark")
	end

	-- a wake has a way back: the events that lit the standby screen are
	-- gone but the view stays (still printing), so dark again, as the
	-- blank screensaver under it would be
	local open = {}
	for _, e in ipairs(self.ev.store.open) do open[e.id] = true end
	if takeover.restoreDark({ woke = self.wokeIds, open = open, ssActive = ssActive,
			viewUp = self.view ~= nil and self.viewOwner == "takeover" }) then
		self.wokeIds = {}
		appletManager:callService("setBrightness", "off")
		self:_log("takeover: waking events gone, screen dark again")
	end
end


function _showTakeover(self, ssActive)
	if self.view then
		if self.view:isShown() then return end
		-- covered: replaced by a new view on top only when screensavers
		-- covered it (the clock or blank screen came up over it), never over
		-- the standby overlay, an alarm or a popup. At most once per
		-- REPLACE_EVERY, as a guard against a window that keeps coming back.
		if not takeover.replaceCovered(self:_windowsAbove(self.view.window)) then return end
		local t = self:_mono()
		if self.replacedAt and t - self.replacedAt < REPLACE_EVERY then return end
		self.replacedAt = t
		if self.viewOwner == "takeover" then
			-- our own view: move it back to the top (Window:show of a window
			-- already on the stack: no new push, its screensaver
			-- registration and the wake state stay)
			self:_log("takeover: view covered by a screensaver, raising it")
			self.view.window:show(Window.transitionNone)
			return
		end
		-- the menu view is a plain window: a takeover view replaces it
		self:_log("takeover: menu view covered by a screensaver, replacing it")
		self.view:hide(Window.transitionNone)
	end
	local ss = ssActive and appletManager:getAppletInstance("ScreenSavers") or nil
	local View = self:_viewClass()
	local v = View(self)
	self.view, self.viewOwner = v, "takeover"
	self:_refreshView()
	if ss then
		v.asScreensaver = true
		v.ssSaved = { scroll = ss.scrollAllowed, actions = ss.ssAllowedActions, mouse = ss.mouseAllowed }
		ss:screensaverWindow(v.window, false, nil, true, "PrintWatch")
	else
		-- an urgent alert over a busy screen: no screensaver on top of it
		-- (done and cancelled never come here: they wait for one)
		v.window:setAllowScreensaver(false)
	end
	self:_log("takeover: show view" .. (ss and " as screensaver" or ""))
	v:show(Window.transitionFadeIn)
end


-- The windows above w on the window stack, top first, as
-- { screensaver = , transparent = } for takeover.replaceCovered.
function _windowsAbove(self, w)
	local above = {}
	for _, win in ipairs(Framework.windowStack) do
		if win == w then return above end
		above[#above + 1] = { screensaver = win:getIsScreensaver() == true,
		                      transparent = win:getTransparent() == true }
	end
	-- not on the stack at all: nothing to replace it over
	return {}
end


-- The owner's screensaver comes back after the view: when no screensaver
-- window is left under it, restart the timer.
function _restartScreensaverIfNone(self)
	local ss = appletManager:getAppletInstance("ScreenSavers")
	if ss and type(ss.active) == "table" and #ss.active == 0 then
		appletManager:callService("restartScreenSaverTimer")
	end
end


-- chip tap: this printer stays in the hero for hero.PIN seconds
function pinHero(self, id)
	hero.pin(self.heroSt, id, self:_mono())
	self:_refreshView()
end


----------------------------------------------------------------------------
-- Settings > Printers (settingsui.lua)

function openSettings(self, menuItem)
	if not self.setupUi then
		if self:getSettings().debug then package.loaded[SETTINGS_UI] = nil end
		self.setupUi = require(SETTINGS_UI)(self)
	end
	self.setupUi:openMain()
end


-- called by settingsui when its last window is gone
function settingsClosed(self, ui)
	if self.setupUi == ui then
		self.setupUi = nil
		self:_log("settings: closed")
	end
end


function backends(self)
	return BACKENDS
end


-- The Touch's own IPv4 address (wlan0, else eth0), for the scan's /24.
function touchIp(self)
	for _, iface in ipairs({ "wlan0", "eth0" }) do
		local ok, out = pcall(function()
			local f = io.popen("ifconfig " .. iface .. " 2>/dev/null")
			if not f then return nil end
			local s = f:read("*a")
			f:close()
			return s
		end)
		local ip = ok and setup.ifconfigIp(out)
		if ip then return ip end
	end
	return nil
end


-- Add a printer (devices.add dedupes) and start polling it. Returns the
-- entry and whether it is new.
function addDevice(self, d)
	local dev, new = devicesUtil.add(self.devices, d)
	if new then
		self.byId[dev.id] = dev
		if BACKENDS[dev.type] then self.poller:add(dev.id, self:_mono()) end
		self:storeSettings()
		self:_log("settings: added " .. dev.id .. " as " .. tostring(dev.name)
			.. ((dev.user or dev.apikey) and " with credentials" or ""))
	else
		self:_log("settings: " .. dev.id .. " already in the list")
	end
	if self.view then self:_refreshView() end
	return dev, new
end


-- Remove a printer: no more polls, its status, open events and hero pin go.
function removeDevice(self, id)
	if not devicesUtil.get(self.devices, id) then return end
	devicesUtil.remove(self.devices, id)
	self.byId[id] = nil
	self.poller:remove(id)
	self.statuses[id] = nil
	self.lastGood[id] = nil
	self.rateMemo[id] = nil
	self.ev:forgetDevice(id)
	self.ev.changed = false
	if self.heroSt.pinned == id then self.heroSt.pinned, self.heroSt.pinnedUntil = nil, nil end
	if self.heroSt.current == id then self.heroSt.current, self.heroSt.since = nil, nil end
	if self.lastHero == id then self.lastHero = nil end
	self:storeSettings()
	self:_log("settings: removed " .. id)
	if self.view then self:_refreshView() end
end


function renameDevice(self, id, name)
	devicesUtil.rename(self.devices, id, name)
	self:storeSettings()
	self:_log("settings: renamed " .. id .. " to " .. tostring(name))
	if self.view then self:_refreshView() end
end


function moveDevice(self, id, delta)
	devicesUtil.move(self.devices, id, delta)
	self:storeSettings()
	local order = {}
	for i, dev in ipairs(self.devices) do order[i] = tostring(dev.name) end
	self:_log("settings: moved " .. id .. " by " .. delta .. ": " .. table.concat(order, ", "))
	if self.view then self:_refreshView() end
end


-- fields: user, pass, apikey; false clears one. Never logged.
function setDeviceCredentials(self, id, fields)
	local dev = devicesUtil.get(self.devices, id)
	if not dev then return end
	for _, k in ipairs({ "user", "pass", "apikey" }) do
		if fields[k] ~= nil then dev[k] = fields[k] or nil end
	end
	self:storeSettings()
	self:_log("settings: credentials " .. ((dev.user or dev.apikey) and "set" or "cleared") .. " for " .. id)
end


function setDebug(self, on)
	local settings = self:getSettings()
	-- logged while debug is still on, so both switches show in the log
	if not on then self:_log("settings: debug log off") end
	settings.debug = on and true or false
	if on then self:_log("settings: debug log on") end
	self:storeSettings()
end
