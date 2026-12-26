-- PrintWatch printer view: layout C, "hero + strip", on the 480x272 screen.
--
-- Hero (top): thumbnail (or a drawn FDM/resin icon) on the left; name and
-- state, file, big percent, progress bar, time left and finish time on the
-- right. Strip (bottom 72 px): one chip per other printer, or one quiet
-- "Touch offline" line while the Touch itself is offline.
--
-- Text is jive Labels styled by an inline skin; the backgrounds, dots, bar,
-- thumbnail and fallback icons are drawn on one full-screen Canvas under them.
--
--   local v = view.new(applet)   -- a new Window each time
--   v:update(heroId, devices, statuses, eventTop, eventCount)
--   v:show([transition]); v:hide(); v:isShown()
-- With eventTop (an open event { device, kind, message, total, at }) the
-- hero is that event's screen: green Done, red Failed or Lost contact,
-- amber Needs attention, grey Cancelled.
-- A tap on a chip calls applet:pinHero(id) (the "+N" chip pages the strip),
-- a tap anywhere else calls applet:viewTapped(v), which returns true when it
-- handled the tap (else the tap goes on to the other listeners, such as the
-- stock standby "power on" overlay). The tap listener is added by show(), so
-- it runs before listeners added earlier (screensaverWindow's).
-- isShown() is true only while no opaque window is above it (see the
-- EVENT_WINDOW_ACTIVE/INACTIVE listeners).
-- When the window goes away for any reason, applet:viewClosed(v) is called.

local ipairs, pairs, tostring, type = ipairs, pairs, tostring, type
local math, os, string, table = math, os, string, table

local oo            = require("loop.simple")

local Canvas        = require("jive.ui.Canvas")
local Font          = require("jive.ui.Font")
local Group         = require("jive.ui.Group")
local Label         = require("jive.ui.Label")
local Tile          = require("jive.ui.Tile")
local Window        = require("jive.ui.Window")

local fmt           = require("applets.PrintWatch.touchkit_fmt")
local status        = require("applets.PrintWatch.status")
local thumbs        = require("applets.PrintWatch.thumbs")

local EVENT_CONSUME         = jive.ui.EVENT_CONSUME
local EVENT_UNUSED          = jive.ui.EVENT_UNUSED
local EVENT_MOUSE_PRESS     = jive.ui.EVENT_MOUSE_PRESS
local EVENT_WINDOW_POP      = jive.ui.EVENT_WINDOW_POP
local EVENT_WINDOW_ACTIVE   = jive.ui.EVENT_WINDOW_ACTIVE
local EVENT_WINDOW_INACTIVE = jive.ui.EVENT_WINDOW_INACTIVE
local LAYOUT_NONE       = jive.ui.LAYOUT_NONE


module(..., oo.class)


-- Layout (pixels)
local SW, SH = 480, 272
local THUMB = { x = 12, y = 12, w = 170, h = 170 }
local TX, TW = 196, 270              -- hero text block, right margin 14
local BAR = { x = TX, y = 118, w = TW, h = 10 }
local STRIP_Y = 200                  -- strip top border
local CHIP_Y, CHIP_H = 210, 52
local CHIP_X, CHIP_W_ALL, CHIP_GAP = 10, 460, 6
local MAX_CHIPS = 4
local FILE_CHARS = 32

-- Colours from the mockup (Surface colours are 0xRRGGBBAA)
local C = {
	bg      = 0x0b0b0cff,
	thumbBg = 0x17171aff,
	barBg   = 0x2a2a2dff,
	chipBg  = 0x151517ff,
	chipErr = 0x2a1516ff,
	line    = 0x232326ff,
	icon    = 0x3a3a3fff,
	iconHi  = 0x5b5b60ff,
	green   = 0x38c172ff,
	orange  = 0xff8a1fff,
	amber   = 0xf2b01eff,
	red     = 0xe5484dff,
	idle    = 0x5b5b60ff,
	off     = 0x2e2e31ff,
	offRim  = 0x555555ff,
	white   = 0xe8e8e8ff,
	-- event hero backgrounds
	evGreen = 0x1f7a45ff,
	evRed   = 0x8e2328ff,
	evAmber = 0x8a5d00ff,
	evGrey  = 0x3a3a3fff,
}

-- Label colours ({ r, g, b }); each one is a style variant
local FG = {
	fg    = { 0xe8, 0xe8, 0xe8 },
	dim   = { 0x8a, 0x8a, 0x8f },
	red   = { 0xff, 0x8a, 0x8d },
	amber = { 0xf2, 0xb0, 0x1e },
	green = { 0x38, 0xc1, 0x72 },
}

local DOT = "\194\183"   -- middle dot

local EVENT_TITLE = {
	done = "Done", failed = "Failed", lost = "Lost contact",
	attention = "Needs attention", cancelled = "Cancelled",
}
local EVENT_BG = {
	done = "evGreen", failed = "evRed", lost = "evRed", attention = "evAmber", cancelled = "evGrey",
}
local EV_SIZES = { 50, 40, 32, 26 }   -- event title font sizes, largest that fits


local fonts = {}
local function font(size, bold)
	local key = size .. (bold and "b" or "")
	if not fonts[key] then
		fonts[key] = Font:load(bold and "fonts/FreeSansBold.ttf" or "fonts/FreeSans.ttf", size)
	end
	return fonts[key]
end


-- Chip slot geometry for n chips (equal widths, like flex: 1)
local function chipRect(n, i)
	local w = math.floor((CHIP_W_ALL - CHIP_GAP * (n - 1)) / n)
	return CHIP_X + (i - 1) * (w + CHIP_GAP), CHIP_Y, w, CHIP_H
end


local function label(x, y, w, h, size, bold, colour, extra)
	local s = {
		position = LAYOUT_NONE, x = x, y = y, w = w, h = h, zOrder = 10,
		font = font(size, bold), fg = FG[colour], align = "left",
	}
	for k, v in pairs(extra or {}) do s[k] = v end
	return s
end


local skin
local function buildSkin()
	if skin then return skin end
	local s = {
		bgImg = Tile:fillColor(C.bg),
		pwCanvas = { position = LAYOUT_NONE, x = 0, y = 0, w = SW, h = SH, zOrder = 1 },
		pwOffline = label(CHIP_X, CHIP_Y + 16, CHIP_W_ALL, 20, 13, false, "dim", { align = "center" }),
	}
	-- one style per colour for the variable-colour labels
	for c in pairs(FG) do
		-- title line: bold name, then the state word
		s["pwTitle_" .. c] = {
			position = LAYOUT_NONE, x = TX + 15, y = 12, w = TW - 15, h = 20, zOrder = 10,
			order = { "name", "state" },
			name = { font = font(15, true), fg = FG.fg, align = "left" },
			state = { font = font(15), fg = FG[c], align = "left", padding = { 6, 0, 0, 0 } },
		}
		s["pwFile_" .. c] = label(TX, 34, TW, 16, 12, false, c)
		-- big percent: "42" then a smaller "%"
		s["pwBig_" .. c] = {
			position = LAYOUT_NONE, x = TX - 2, y = 61, w = TW, h = 56, zOrder = 10,
			order = { "num", "sign" },
			num = { font = font(50, true), fg = FG[c], align = "bottom-left" },
			sign = { font = font(24, true), fg = FG[c], align = "bottom-left", padding = { 1, 0, 0, 0 } },
		}
		s["pwTime_" .. c] = {
			position = LAYOUT_NONE, x = TX, y = 142, w = TW, h = 26, zOrder = 10,
			order = { "left", "rest" },
			left = { font = font(20), fg = FG[c], align = "bottom-left" },
			rest = { font = font(13), fg = FG.dim, align = "bottom-left", padding = { 5, 0, 0, 0 } },
		}
	end
	-- event screen: the title word, largest size that fits, and its detail
	for _, size in ipairs(EV_SIZES) do
		s["pwEvBig" .. size] = label(TX - 2, 61, TW, 56, size, true, "fg", { align = "bottom-left" })
	end
	s.pwEvDetail = label(TX, 142, TW, 26, 20, false, "fg", { align = "bottom-left" })
	for n = 1, MAX_CHIPS do
		for i = 1, n do
			local x, y, w = chipRect(n, i)
			s["pwChipName" .. n .. "_" .. i] = label(x + 22, y + 5, w - 30, 16, 12, true, "fg")
			s["pwChipMore" .. n .. "_" .. i] = label(x + 8, y + 5, w - 16, 16, 12, true, "fg")
			for c in pairs(FG) do
				s["pwChipLine" .. n .. "_" .. i .. "_" .. c] = label(x + 8, y + 28, w - 16, 16, 12, false, c)
			end
		end
	end
	skin = { pwview = s }
	return skin
end


-- Ellipsize s with fmt.ellipsize until it fits w pixels in f. Results are
-- cached by (text, font, width, maxChars): the view renders every second
-- and font:width is the costly part.
local fitCache, fitCount = {}, 0
local FIT_CACHE_MAX = 300

local function fit(s, f, w, maxChars)
	s = tostring(s or "")
	local key = s .. "\0" .. w .. "\0" .. (maxChars or 64)
	local byFont = fitCache[f]
	local hit = byFont and byFont[key]
	if hit then return hit end

	local n = maxChars or 64
	local out = fmt.ellipsize(s, n)
	while n > 4 and f:width(out) > w do
		n = n - 1
		out = fmt.ellipsize(s, n)
	end

	if fitCount >= FIT_CACHE_MAX then fitCache, fitCount = {}, 0 end
	if not fitCache[f] then fitCache[f] = {} end
	fitCache[f][key] = out
	fitCount = fitCount + 1
	return out
end


-- "HTTP/1.1 401 Unauthorized" -> "401 Unauthorized"; whitespace collapsed
local function shortMessage(m)
	m = string.gsub(tostring(m), "%s+", " ")
	return string.match(m, "^HTTP/%d+%.%d+ (.*)$") or m
end


-- Accent (Surface colour name) for a state's dot and bar.
local function accentFor(s)
	if not s or s.reachable == false then return "off" end
	local st = s.state
	if st == "printing" then return "orange" end
	if st == "paused" or st == "attention" then return "amber" end
	if st == "complete" then return "green" end
	if st == "error" then return "red" end
	if st == "unknown" then return s.message and "red" or "idle" end
	return "idle"
end


local function percent(s)
	if type(s.progress) ~= "number" then return nil end
	return math.floor(math.max(0, math.min(1, s.progress)) * 100 + 0.5)
end


-- Chip second line: text and colour variant.
local function chipLine(s)
	if not s then return "...", "dim" end
	if s.reachable == false then return "offline", "dim" end
	local st = s.state
	if st == "printing" then
		local p, left = percent(s), fmt.duration(s.left)
		local t = p and (p .. "%") or "printing"
		if left then t = t .. " " .. DOT .. " " .. (s.leftEstimated and "~" or "") .. left end
		return t, "fg"
	elseif st == "paused" then
		return "paused", "amber"
	elseif st == "attention" then
		return s.message and shortMessage(s.message) or "attention", "amber"
	elseif st == "complete" then
		return "done", "green"
	elseif st == "cancelled" then
		return "cancelled", "dim"
	elseif st == "error" then
		return s.message and shortMessage(s.message) or "error", "red"
	elseif st == "unknown" then
		if s.message then return shortMessage(s.message), "red" end
		return "unknown", "dim"
	end
	return "idle", "dim"
end


local STATE_WORD = {
	printing = "printing", paused = "paused", attention = "needs attention",
	complete = "done", cancelled = "cancelled", error = "error", idle = "idle",
	unknown = "unknown",
}


function __init(self, applet)
	local obj = oo.rawnew(self)
	obj.applet = applet
	obj.page = 0
	obj.chips = {}
	obj.shown = false

	local w = Window("pwview")
	w:setSkin(buildSkin())
	w:reSkin()
	w:setShowFrameworkWidgets(false)
	obj.window = w

	obj.canvas = Canvas("pwCanvas", function(screen) obj:_draw(screen) end)
	w:addWidget(obj.canvas)

	obj.title = Group("pwTitle_dim", { name = Label("name", ""), state = Label("state", "") })
	obj.file = Label("pwFile_dim", "")
	obj.big = Group("pwBig_fg", { num = Label("num", ""), sign = Label("sign", "") })
	obj.time = Group("pwTime_fg", { left = Label("left", ""), rest = Label("rest", "") })
	obj.offline = Label("pwOffline", "")
	obj.evBig = Label("pwEvBig" .. EV_SIZES[1], "")
	obj.evDetail = Label("pwEvDetail", "")
	for _, wd in ipairs({ obj.title, obj.file, obj.big, obj.time, obj.offline, obj.evBig, obj.evDetail }) do
		w:addWidget(wd)
	end
	obj.chipNames, obj.chipLines = {}, {}
	for i = 1, MAX_CHIPS do
		obj.chipNames[i] = Label("pwChipName" .. MAX_CHIPS .. "_" .. i, "")
		obj.chipLines[i] = Label("pwChipLine" .. MAX_CHIPS .. "_" .. i .. "_dim", "")
		w:addWidget(obj.chipNames[i])
		w:addWidget(obj.chipLines[i])
	end

	-- On screen only while active. Window:show() of another window sends
	-- EVENT_WINDOW_INACTIVE (and EVENT_HIDE) to the old top window only when
	-- the new window is not transparent (jive/ui/Window.lua on the Touch,
	-- show(), lines 370-384), so a screensaver or an opaque popup above
	-- makes the view inactive, and the transparent standby "power on"
	-- overlay does not. Uncovered again, it gets EVENT_WINDOW_ACTIVE.
	-- Window:hide() of a window that is not on top sends only
	-- EVENT_WINDOW_POP (lines 587-634, wasVisible false).
	w:addListener(EVENT_WINDOW_ACTIVE, function()
		obj.shown = true
		return EVENT_UNUSED
	end)
	w:addListener(EVENT_WINDOW_INACTIVE, function()
		obj.shown = false
		return EVENT_UNUSED
	end)
	w:addListener(EVENT_WINDOW_POP, function()
		obj.shown = false
		obj.gone = true
		if applet.viewClosed then applet:viewClosed(obj) end
		return EVENT_UNUSED
	end)
	return obj
end


function show(self, transition)
	if not self.tapListener then
		self.tapListener = self.window:addListener(EVENT_MOUSE_PRESS, function(event)
			return self:_tap(event:getMouse()) and EVENT_CONSUME or EVENT_UNUSED
		end)
	end
	self.window:show(transition)
end


function hide(self, transition)
	self.window:hide(transition)
end


function isShown(self)
	return self.shown == true
end


-- true when the tap was handled here
function _tap(self, x, y)
	for _, c in ipairs(self.chips) do
		if x >= c.x and x < c.x + c.w and y >= c.y and y < c.y + c.h then
			if c.more then
				self.page = self.page + 1
				self:_render()
			else
				self.applet:pinHero(c.id)
			end
			return true
		end
	end
	return self.applet:viewTapped(self) ~= false
end


-- Store the latest data and redraw. eventTop (optional) is an open event
-- { device=, kind=, message=, total=, at=, since= }: its printer goes in the hero
-- with the event's title and colour. eventCount is the number of open
-- events (the others show as "+N more").
function update(self, heroId, devices, statuses, eventTop, eventCount)
	self.heroId = eventTop and eventTop.device or heroId
	self.devices = devices or {}
	self.statuses = statuses or {}
	self.eventTop = eventTop
	self.eventCount = eventCount or (eventTop and 1 or 0)
	self:_render()
end


function _setLabel(self, wd, style, text)
	wd:setStyle(style)
	wd:setValue(text)
end


function _render(self)
	local now = os.time()
	local devices, statuses = self.devices or {}, self.statuses or {}
	local heroDev
	for _, d in ipairs(devices) do
		if d.id == self.heroId then heroDev = d end
	end
	self.heroDev = heroDev
	self:_renderHero(heroDev, heroDev and statuses[heroDev.id], now)

	-- strip: everyone but the hero, in list order
	local others = {}
	for _, d in ipairs(devices) do
		if d ~= heroDev then others[#others + 1] = d end
	end
	local shown, more = others, nil
	if #others > MAX_CHIPS then
		local pages = math.ceil(#others / (MAX_CHIPS - 1))
		local p = self.page % pages
		shown = {}
		for i = p * (MAX_CHIPS - 1) + 1, math.min(#others, (p + 1) * (MAX_CHIPS - 1)) do
			shown[#shown + 1] = others[i]
		end
		more = #others - #shown
	end

	local offline = self.applet.offline == true
	self.offline:setValue(offline and "Touch offline" or "")
	self.chips = {}
	local n = #shown + (more and 1 or 0)
	for i = 1, MAX_CHIPS do
		local name, line, colour, nameStyle = "", "", "dim", "pwChipName"
		local slotN, slotI = math.max(n, 1), math.min(i, math.max(n, 1))
		if not offline and i <= n then
			local x, y, w, h = chipRect(n, i)
			local f = font(12, true)
			local chip = { x = x, y = y, w = w, h = h }
			if i <= #shown then
				local d = shown[i]
				local s = statuses[d.id]
				chip.id = d.id
				chip.accent = accentFor(s)
				name = fit(d.name or d.id, f, w - 30)
				line, colour = chipLine(s)
				line = fit(line, font(12), w - 16)
				chip.err = colour == "red"
			else
				chip.more = true
				chip.accent = nil
				name = "+" .. more
				line = "more"
				nameStyle = "pwChipMore"
			end
			self.chips[#self.chips + 1] = chip
		end
		self:_setLabel(self.chipNames[i], nameStyle .. slotN .. "_" .. slotI, name)
		self:_setLabel(self.chipLines[i], "pwChipLine" .. slotN .. "_" .. slotI .. "_" .. colour, line)
	end

	-- The canvas covers the whole screen: redraw it only when something it
	-- draws changed (labels redraw themselves).
	local sig = self:_canvasSig()
	if sig ~= self.drawnSig then
		self.drawnSig = sig
		self.canvas:reDraw()
	end
end


-- Everything _draw depends on, as one string.
function _canvasSig(self)
	local parts = {
		tostring(self.heroDev and self.heroDev.id), tostring(self.heroKind),
		tostring(self.heroAccent), tostring(self.heroBg),
		self.heroBar and tostring(math.floor(BAR.w * self.heroBar + 0.5)) or "-",
		tostring(self.thumbKey), tostring(self.thumbSrf),
	}
	for _, c in ipairs(self.chips) do
		parts[#parts + 1] = c.x .. "," .. c.w .. "," .. tostring(c.accent) .. "," .. tostring(c.err)
	end
	return table.concat(parts, "|")
end


function _renderHero(self, dev, s, now)
	self.heroAccent, self.heroBar, self.heroBg = nil, nil, nil
	self.heroKind = nil
	if not dev then
		self.title:setStyle("pwTitle_dim")
		local none = #(self.devices or {}) == 0 and tostring(self.applet:string("PRINTWATCH_NONE")) or ""
		self.title:getWidget("name"):setValue(none)
		self.title:getWidget("state"):setValue("")
		self:_setLabel(self.file, "pwFile_dim", "")
		self:_clearBig()
		self:_clearEvent()
		self.time:getWidget("left"):setValue("")
		self.time:getWidget("rest"):setValue("")
		self:_thumb(nil, nil)
		return
	end
	s = s or { state = "unknown" }
	local offline = s.reachable == false
	self.heroKind = s.kind or (dev.type == "mariner" and "resin" or "fdm")
	self.title:getWidget("name"):setValue(fit(dev.name or dev.id, font(15, true), 150))

	if self.eventTop then
		self:_renderEvent(dev, s, self.eventTop)
	else
		self:_clearEvent()
		self:_renderStatus(dev, s, now)
	end

	-- thumbnail
	local entry = (not offline) and thumbs.forHero(s.thumbs) or nil
	self:_thumb(dev, entry)
end


function _clearBig(self)
	self.big:getWidget("num"):setValue("")
	self.big:getWidget("sign"):setValue("")
end


function _clearEvent(self)
	self.evBig:setValue("")
	self.evDetail:setValue("")
end


-- Normal hero: state word, file, big percent and bar, time left.
function _renderStatus(self, dev, s, now)
	local active = status.isActive(s.state)
	local offline = s.reachable == false

	-- title: name and state word
	local word = STATE_WORD[s.state] or tostring(s.state)
	if offline then word = "offline" end
	self.title:setStyle("pwTitle_dim")
	self.title:getWidget("state"):setValue(word)
	self.heroAccent = accentFor(s)

	-- file line, or the reason text for errors
	local fileText, fileColour = s.file and fmt.ellipsize(s.file, FILE_CHARS) or "", "dim"
	local reason = ((s.state == "error" or s.state == "attention"
		or s.state == "unknown") and s.message) or (offline and s.error)
	if reason then
		fileText = shortMessage(reason)
		fileColour = (s.state == "attention" and "amber") or "red"
	end
	self:_setLabel(self.file, "pwFile_" .. fileColour, fit(fileText, font(12), TW))

	-- big number: percent while printing or done, else a state word
	local p = percent(s)
	if (active or s.state == "complete") and p and not offline then
		self.big:setStyle("pwBig_fg")
		self.big:getWidget("num"):setValue(tostring(p))
		self.big:getWidget("sign"):setValue("%")
		self.heroBar = p / 100
	else
		local bigWord = offline and "Offline" or (STATE_WORD[s.state] or "")
		bigWord = string.upper(string.sub(bigWord, 1, 1)) .. string.sub(bigWord, 2)
		self.big:setStyle(s.state == "error" and not offline and "pwBig_red" or "pwBig_dim")
		self.big:getWidget("num"):setValue(fit(bigWord, font(50, true), TW))
		self.big:getWidget("sign"):setValue("")
	end

	-- time left and finish clock, or the total time when done
	local leftText, rest = "", ""
	if active and not offline then
		local left = fmt.duration(s.left)
		if left then
			leftText = (s.leftEstimated and "~" or "") .. left
			rest = "left"
			local at = s.left and fmt.clock(now + s.left)
			if at then rest = rest .. " " .. DOT .. " ~" .. at end
		end
	elseif s.state == "complete" and fmt.duration(s.elapsed) then
		leftText, rest = fmt.duration(s.elapsed), "total"
	end
	self.time:getWidget("left"):setValue(leftText)
	self.time:getWidget("rest"):setValue(rest)
end


-- Event screen: the hero takes the event's colour; the title word replaces
-- the percent and the detail line replaces the time:
--   done       "Done", total print time
--   failed     "Failed", the reason from the backend
--   lost       "Lost contact", when the printer stopped answering
--   attention  "Needs attention", the reason
--   cancelled  "Cancelled"
function _renderEvent(self, dev, s, ev)
	self.heroBg = EVENT_BG[ev.kind] or "evGrey"
	self.heroAccent = "white"

	local more = (self.eventCount or 1) - 1
	self.title:setStyle("pwTitle_fg")
	self.title:getWidget("state"):setValue(more > 0 and ("+" .. more .. " more") or "")

	self:_setLabel(self.file, "pwFile_fg",
		fit(s.file and fmt.ellipsize(s.file, FILE_CHARS) or "", font(12), TW))

	self:_clearBig()
	self.time:getWidget("left"):setValue("")
	self.time:getWidget("rest"):setValue("")

	local title = EVENT_TITLE[ev.kind] or tostring(ev.kind)
	local size = EV_SIZES[#EV_SIZES]
	for _, sz in ipairs(EV_SIZES) do
		if font(sz, true):width(title) <= TW then size = sz; break end
	end
	self.evBig:setStyle("pwEvBig" .. size)
	self.evBig:setValue(fit(title, font(size, true), TW))

	local detail = ""
	if ev.kind == "done" then
		local total = fmt.duration(ev.total or (s.state == "complete" and s.elapsed) or nil)
		if total then detail = total .. " total" end
	elseif ev.kind == "lost" then
		local at = fmt.clock(ev.since or ev.at)
		detail = at and ("no reply since " .. at) or "no reply"
	elseif ev.message then
		detail = shortMessage(ev.message)
	end
	self.evDetail:setValue(fit(detail, font(20), TW))
end


-- Ask for the hero thumbnail; draw it when it arrives (if still wanted).
-- Asked again on later renders while no surface came back: thumbs.get
-- answers a recent failure from its cache and fetches again after 60 s.
function _thumb(self, dev, entry)
	local key = entry and (dev.id .. " " .. entry.url) or nil
	if key == self.thumbKey and (self.thumbSrf or self.thumbWaiting or not key) then return end
	if key ~= self.thumbKey then
		self.thumbKey = key
		self.thumbSrf = nil
		self.thumbLogged = nil
	end
	if not key then return end
	self.thumbWaiting = true
	local headers = self.applet.headersFor and self.applet:headersFor(dev) or nil
	thumbs.get(dev, entry, function(srf)
		if self.thumbKey ~= key then return end
		self.thumbWaiting = false
		-- log the first answer per key (retries of a failure stay quiet)
		if self.applet._log and not self.thumbLogged then
			self.thumbLogged = true
			local w, h
			if srf then w, h = srf:getSize() end
			self.applet:_log(string.format("thumb %s %s: %s", tostring(dev.name), entry.url,
				srf and (w .. "x" .. h) or "failed"))
		end
		if srf then
			self.thumbSrf = srf
			self.canvas:reDraw()
		end
	end, nil, nil, headers)
end


-- Rounded rectangle from rectangles and circles (r is capped so the
-- corner circles stay inside the box).
local function roundRect(srf, x, y, w, h, r, colour)
	r = math.min(r, math.floor((h - 1) / 2), math.floor((w - 1) / 2))
	srf:filledRectangle(x + r, y, x + w - 1 - r, y + h - 1, colour)
	srf:filledRectangle(x, y + r, x + w - 1, y + h - 1 - r, colour)
	srf:filledCircle(x + r, y + r, r, colour)
	srf:filledCircle(x + w - 1 - r, y + r, r, colour)
	srf:filledCircle(x + r, y + h - 1 - r, r, colour)
	srf:filledCircle(x + w - 1 - r, y + h - 1 - r, r, colour)
end


local function dot(srf, cx, cy, accent)
	if accent == "off" then
		srf:filledCircle(cx, cy, 4, C.off)
		srf:circle(cx, cy, 4, C.offRim)
	else
		srf:filledCircle(cx, cy, 4, C[accent] or C.idle)
		srf:aacircle(cx, cy, 4, C[accent] or C.idle)
	end
end


-- Plain printer icons for a hero without a thumbnail.
local function fdmIcon(srf, cx, cy)
	local lo, hi = C.icon, C.iconHi
	srf:filledRectangle(cx - 52, cy - 52, cx - 45, cy + 44, lo)       -- left post
	srf:filledRectangle(cx + 45, cy - 52, cx + 52, cy + 44, lo)       -- right post
	srf:filledRectangle(cx - 52, cy - 52, cx + 52, cy - 45, lo)       -- top frame
	srf:filledRectangle(cx - 45, cy - 22, cx + 45, cy - 17, lo)       -- gantry
	srf:filledRectangle(cx - 12, cy - 30, cx + 6, cy - 10, hi)        -- print head
	srf:filledTrigon(cx - 7, cy - 10, cx + 1, cy - 10, cx - 3, cy - 3, hi)  -- nozzle
	srf:filledRectangle(cx - 20, cy + 14, cx + 14, cy + 30, hi)       -- part
	srf:filledRectangle(cx - 40, cy + 31, cx + 40, cy + 37, lo)       -- bed
	srf:filledRectangle(cx - 58, cy + 44, cx + 58, cy + 50, lo)       -- base
end

local function resinIcon(srf, cx, cy)
	local lo, hi = C.icon, C.iconHi
	srf:filledRectangle(cx + 30, cy - 55, cx + 37, cy + 30, lo)       -- z column
	srf:filledRectangle(cx - 40, cy - 40, cx + 30, cy - 34, lo)       -- arm
	srf:filledRectangle(cx - 36, cy - 34, cx + 20, cy - 28, hi)       -- build plate
	srf:filledRectangle(cx - 22, cy - 28, cx + 6, cy - 2, hi)         -- part (upside down)
	srf:filledTrigon(cx - 50, cy + 10, cx + 40, cy + 10, cx + 30, cy + 30, lo)
	srf:filledTrigon(cx - 50, cy + 10, cx + 30, cy + 30, cx - 40, cy + 30, lo)  -- vat
	srf:filledRectangle(cx - 58, cy + 34, cx + 58, cy + 42, lo)       -- base
end


function _draw(self, srf)
	-- event screen: the hero area takes the event's colour
	if self.heroBg then
		srf:filledRectangle(0, 0, SW - 1, STRIP_Y - 1, C[self.heroBg])
	end

	-- thumbnail frame and content
	roundRect(srf, THUMB.x, THUMB.y, THUMB.w, THUMB.h, 6, C.thumbBg)
	local cx, cy = THUMB.x + THUMB.w / 2, THUMB.y + THUMB.h / 2
	if self.thumbSrf then
		local w, h = self.thumbSrf:getSize()
		self.thumbSrf:blit(srf, math.floor(cx - w / 2), math.floor(cy - h / 2))
	elseif self.heroDev then
		if self.heroKind == "resin" then resinIcon(srf, cx, cy) else fdmIcon(srf, cx, cy) end
	end

	-- hero dot and progress bar
	if self.heroDev then
		dot(srf, TX + 4, 21, self.heroAccent)
	end
	if self.heroBar then
		local b, r = BAR, BAR.h / 2
		roundRect(srf, b.x, b.y, b.w, b.h, r, C.barBg)
		local fw = math.floor(b.w * self.heroBar + 0.5)
		if fw > 0 then
			roundRect(srf, b.x, b.y, math.max(fw, b.h), b.h, r, C[self.heroAccent] or C.orange)
		end
	end

	-- strip
	srf:hline(0, SW - 1, STRIP_Y, C.line)
	for _, c in ipairs(self.chips) do
		roundRect(srf, c.x, c.y, c.w, c.h, 6, c.err and C.chipErr or C.chipBg)
		if c.accent then dot(srf, c.x + 12, c.y + 13, c.accent) end
	end
end
