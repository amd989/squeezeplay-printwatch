-- PrintWatch settings: Settings > Printers.
--
--   Find printers   scan the Touch's /24 (touchkit.scan, read-only GETs from
--                   the backends' probes), tick results, Add selected
--   Add manually    type, IP address, port
--   <printer>       Rename, Credentials and Clear credentials (PrusaLink,
--                   OctoPrint), Move up, Move down, Remove (confirmed)
--   Debug log       on/off (settings.debug)
-- Adding asks for the credentials the type needs (PrusaLink username and
-- password, OctoPrint API key; empty answers are allowed and store none),
-- then a name (the scan hostname, else the type and the last address
-- part), then calls applet:addDevice.
--
--   local ui = SettingsUI(applet); ui:openMain()
-- The applet owns the device list and the poller: this file only calls
-- applet:addDevice, removeDevice, renameDevice, moveDevice,
-- setDeviceCredentials, setDebug, touchIp, backends and _log.
--
-- Debug (applet._debugCommand "set ..."): debugCommand(words) drives the
-- open windows the way taps would: pick <text> runs the callback of (or
-- toggles) the first item of the top window whose text contains <text>;
-- input [text] puts text in the top window's text field (no text: keeps
-- the prefilled value) and submits it as the keyboard's Go does; clear
-- empties the field and submits; list logs the top window's items; back
-- closes the top window, close closes them all.

local ipairs, pairs, tostring, type = ipairs, pairs, tostring, type
local string, table = string, table
local require = require

local oo                = require("loop.simple")
local json              = require("json")

local Checkbox          = require("jive.ui.Checkbox")
local ContextMenuWindow = require("jive.ui.ContextMenuWindow")
local Framework         = require("jive.ui.Framework")
local Group             = require("jive.ui.Group")
local Keyboard          = require("jive.ui.Keyboard")
local SimpleMenu        = require("jive.ui.SimpleMenu")
local Textinput         = require("jive.ui.Textinput")
local Window            = require("jive.ui.Window")

local devices           = require("applets.PrintWatch.touchkit_devices")
local http              = require("applets.PrintWatch.touchkit_http")
local scan              = require("applets.PrintWatch.touchkit_scan")
local setup             = require("applets.PrintWatch.setup")

local EVENT_UNUSED      = jive.ui.EVENT_UNUSED
local EVENT_WINDOW_POP  = jive.ui.EVENT_WINDOW_POP


module(..., oo.class)


local SCAN_TIMEOUT = 1.5      -- seconds per probe
local SCAN_CONCURRENCY = 12   -- probes in flight


local function trim(s)
	return (string.gsub(tostring(s or ""), "^%s*(.-)%s*$", "%1"))
end


function __init(self, applet)
	local obj = oo.rawnew(self)
	obj.applet = applet
	obj.entries = {}      -- our open windows, bottom first: { window, menu, prompt }
	obj.results = {}      -- scan rows (setup.addResult)
	obj.selected = {}     -- row id -> ticked
	return obj
end


function _str(self, token, ...)
	return self.applet:string(token, ...)
end


function _log(self, line)
	self.applet:_log("settings: " .. line)
end


-- Show a window of ours and keep track of it until it is popped.
function _push(self, window, menu, onPop)
	local entry = { window = window, menu = menu }
	self.entries[#self.entries + 1] = entry
	window:addListener(EVENT_WINDOW_POP, function()
		for i, e in ipairs(self.entries) do
			if e == entry then table.remove(self.entries, i); break end
		end
		if onPop then onPop() end
		if #self.entries == 0 then self.applet:settingsClosed(self) end
		return EVENT_UNUSED
	end)
	window:show()
	return entry
end


function isOpen(self)
	return #self.entries > 0
end


-- Row text for a printer in the list: "voron (Moonraker, 192.0.2.93)".
function _deviceLabel(self, dev)
	local b = self.applet:backends()[dev.type]
	return setup.label({ type = dev.type, host = dev.host, port = dev.port, hostname = dev.name },
		b and b.defaultPort)
end


----------------------------------------------------------------------------
-- Settings > Printers

function openMain(self)
	if self.main then
		self.main.window:show()
		return
	end
	local w = Window("text_list", self:_str("PRINTWATCH_SETTINGS"), "settingstitle")
	local menu = SimpleMenu("menu")
	w:addWidget(menu)
	self.main = self:_push(w, menu, function() self.main = nil end)
	self:_fillMain()
	self:_log("open")
end


function _fillMain(self)
	if not self.main then return end
	local applet = self.applet
	local items = {
		{ text = self:_str("PRINTWATCH_FIND"), sound = "WINDOWSHOW",
		  callback = function() self:openScan() end },
		{ text = self:_str("PRINTWATCH_ADD_MANUAL"), sound = "WINDOWSHOW",
		  callback = function() self:openManual() end },
	}
	for _, dev in ipairs(applet.devices) do
		local id = dev.id
		items[#items + 1] = { text = self:_deviceLabel(dev), sound = "WINDOWSHOW",
			callback = function() self:openPrinter(id) end }
	end
	items[#items + 1] = { text = self:_str("PRINTWATCH_DEBUG_LOG"), style = "item_choice",
		check = Checkbox("checkbox", function(_, on) applet:setDebug(on) end,
			applet:getSettings().debug == true) }
	self.main.menu:setItems(items)
end


-- the device list changed: redraw the screens that show it
function refresh(self)
	self:_fillMain()
	if self.scanEntry then
		setup.markAdded(self.results, self.applet.devices)
		self:_fillScan()
	end
end


----------------------------------------------------------------------------
-- Find printers

function openScan(self)
	if self.scanEntry then
		self.scanEntry.window:show()
		return
	end
	local w = Window("text_list", self:_str("PRINTWATCH_FIND"))
	local menu = SimpleMenu("menu")
	w:addWidget(menu)
	self.scanEntry = self:_push(w, menu, function()
		self:cancelScan()
		self.scanEntry = nil
	end)
	self:startScan()
end


function scanning(self)
	return self.scan ~= nil and not self.scan.done
end


function startScan(self)
	if self:scanning() then return end
	self.results, self.selected = {}, {}
	local ip = self.applet:touchIp()
	if not ip then
		self.progressText = self:_str("PRINTWATCH_NO_IP")
		self:_log("scan: no address for wlan0 or eth0")
		self:_fillScan()
		return
	end
	local hosts = scan.hosts(ip)
	local s = scan.new({
		hosts = hosts,
		probes = setup.probes(self.applet:backends()),
		concurrency = SCAN_CONCURRENCY,
		request = setup.scanRequest(http.request, json.decode, SCAN_TIMEOUT),
	})
	self.scan = s
	self.scanTicks = Framework:getTicks()
	self.progressText = self:_str("PRINTWATCH_SCANNING", 0, #hosts)
	self:_log("scan: start from " .. ip .. ", " .. #hosts .. " hosts")
	self:_fillScan()
	s:start(
		function(r)
			if self.scan ~= s then return end
			local row = setup.addResult(self.results, r, self.applet.devices)
			if row then
				self:_log(string.format("scan: found %s %s:%s hostname=%s%s", r.type, r.host,
					tostring(r.port), tostring(r.hostname), row.added and " (already added)" or ""))
				self:_fillScan()
			end
		end,
		function(n, total)
			if self.scan ~= s then return end
			self.progress = n
			self.progressText = self:_str("PRINTWATCH_SCANNING", n, total)
			self:_setProgress()
		end,
		function()
			if self.scan ~= s then return end
			local secs = (Framework:getTicks() - self.scanTicks) / 1000
			local names = {}
			for _, r in ipairs(self.results) do
				names[#names + 1] = r.type .. "@" .. r.host .. (r.added and "(added)" or "")
			end
			if s.cancelled then
				self.progressText = self:_str("PRINTWATCH_SCAN_CANCELLED", #self.results)
			else
				self.progressText = self:_str("PRINTWATCH_SCAN_DONE", #self.results)
			end
			self:_log(string.format("scan: %s after %.1f s, %d hosts done, %d found: %s",
				s.cancelled and "cancelled" or "done", secs, self.progress or 0, #self.results,
				table.concat(names, " ")))
			self:_fillScan()
		end)
end


function cancelScan(self)
	if self:scanning() then
		self:_log("scan: cancel")
		self.scan:cancel()
	end
end


function _setProgress(self)
	local e = self.scanEntry
	if e and self.progressItem then
		e.menu:setText(self.progressItem, self.progressText)
	end
end


function _fillScan(self)
	local e = self.scanEntry
	if not e then return end
	local backends = self.applet:backends()
	self.progressItem = { text = self.progressText or "", style = "item_no_arrow" }
	local items = { self.progressItem }
	if self:scanning() then
		items[#items + 1] = { text = self:_str("PRINTWATCH_CANCEL"),
			callback = function() self:cancelScan() end }
	else
		items[#items + 1] = { text = self:_str("PRINTWATCH_SCAN_AGAIN"),
			callback = function() self:startScan() end }
	end
	items[#items + 1] = { text = self:_str("PRINTWATCH_ADD_SELECTED"), sound = "WINDOWSHOW",
		callback = function() self:addSelected() end }
	for _, r in ipairs(self.results) do
		local b = backends[r.type]
		local text = setup.label(r, b and b.defaultPort)
		local dev = r.added and devices.get(self.applet.devices, r.id)
		if dev then
			-- already in the list: its name there, the stock check mark, no box
			items[#items + 1] = { text = self:_deviceLabel(dev), style = "item_checked", rowId = r.id }
		else
			local id = r.id
			items[#items + 1] = { text = text, style = "item_choice", rowId = id,
				check = Checkbox("checkbox", function(_, on) self.selected[id] = on end,
					self.selected[id] == true) }
		end
	end
	e.menu:setItems(items)
end


-- Add the ticked rows, one after the other (each with its prompts).
function addSelected(self)
	local queue = {}
	for _, r in ipairs(self.results) do
		if self.selected[r.id] and not r.added then queue[#queue + 1] = r end
	end
	self:_log("add selected: " .. #queue)
	if #queue == 0 then return end
	local i = 0
	local function nextOne()
		i = i + 1
		local r = queue[i]
		if not r then return self:refresh() end
		self.selected[r.id] = nil
		self:_askDevice({ type = r.type, host = r.host, port = r.port, hostname = r.hostname }, nextOne)
	end
	nextOne()
end


----------------------------------------------------------------------------
-- Prompts

-- A text field with the on-screen keyboard. kind: "text" or "secret"
-- (qwerty; a secret is never written to the log), "ip"
-- (Textinput.ipAddressValue, ip keyboard) or "port" (digits, numeric
-- keyboard). onText(text) returns true to accept (the prompt then closes;
-- a window it opened stays on top) or false to refuse (the window bumps).
function _prompt(self, title, initial, kind, onText)
	local w = Window("text_list", title)
	local value, kb, allowed
	if kind == "ip" then
		value, kb = Textinput.ipAddressValue(initial), "ip"
	elseif kind == "port" then
		value, kb, allowed = Textinput.textValue(initial, 1, 5), "numeric", "0123456789"
	else
		value, kb = initial or "", "qwerty"
	end

	local entry
	local function submit(text)
		local ok = onText(text)
		if ok then w:hide() end
		return ok
	end

	local input = Textinput("textinput", value, function(_, v)
		local text
		if type(v) == "table" and v.getValue then text = v:getValue() else text = tostring(v) end
		return submit(text)
	end, allowed)
	local keyboard = Keyboard("keyboard", kb, input)
	local backspace = Keyboard.backspace()
	local group = Group("keyboard_textinput", { textinput = input, backspace = backspace })
	w:addWidget(group)
	w:addWidget(keyboard)
	w:focusWidget(group)

	entry = self:_push(w, nil)
	entry.prompt = { input = input, submit = submit, kind = kind }
	return entry
end


-- The prompt string token for credential field k of a printer type.
local function promptToken(type_, k)
	if k == "apikey" and type_ == "prusalink" then return "PRINTWATCH_ASK_PRUSA_KEY" end
	return ({ user = "PRINTWATCH_ASK_USER", pass = "PRINTWATCH_ASK_PASS",
	          apikey = "PRINTWATCH_ASK_KEY" })[k]
end


-- Credentials (if the type has any), then the name, then add the printer
-- and call done().
function _askDevice(self, cand, done)
	local fields = setup.credentialFields(cand.type) or {}
	local answers = {}
	local where = cand.host

	local function askName()
		self:_prompt(self:_str("PRINTWATCH_ASK_NAME", where), setup.defaultName(cand), "text",
			function(text)
				local name = trim(text)
				if name == "" then return false end
				local dev = { type = cand.type, host = cand.host, port = cand.port, name = name }
				for k, v in pairs(setup.credentials(cand.type, answers)) do
					if v then dev[k] = v end
				end
				self.applet:addDevice(dev)
				self:refresh()
				done()
				return true
			end)
	end

	local ask
	ask = function(i)
		local k = fields[i]
		if not k then return askName() end
		-- an API key: no username or password; no username: no password
		if setup.skipField(cand.type, k, answers) then return ask(i + 1) end
		local token = promptToken(cand.type, k)
		self:_prompt(self:_str(token, where), "", k == "pass" and "secret" or "text", function(text)
			answers[k] = trim(text)
			ask(i + 1)
			return true
		end)
	end
	ask(1)
end


----------------------------------------------------------------------------
-- Add manually

function openManual(self)
	local w = Window("text_list", self:_str("PRINTWATCH_ADD_MANUAL"))
	local menu = SimpleMenu("menu")
	w:addWidget(menu)
	local items = {}
	for _, key in ipairs(setup.ORDER) do
		items[#items + 1] = { text = setup.LABEL[key], sound = "WINDOWSHOW",
			callback = function() self:_manualIp(key) end }
	end
	menu:setItems(items)
	self.manualEntry = self:_push(w, menu, function() self.manualEntry = nil end)
end


function _manualIp(self, key)
	self:_prompt(self:_str("PRINTWATCH_ASK_IP", setup.LABEL[key]), nil, "ip", function(text)
		local ip = setup.parseIp(text)
		if not ip then
			self:_log("manual: bad address " .. tostring(text))
			return false
		end
		self:_manualPort(key, ip)
		return true
	end)
end


function _manualPort(self, key, ip)
	local b = self.applet:backends()[key]
	self:_prompt(self:_str("PRINTWATCH_ASK_PORT", ip), tostring(b.defaultPort), "port", function(text)
		local port = setup.parsePort(text)
		if not port then
			self:_log("manual: bad port " .. tostring(text))
			return false
		end
		local id = devices.idFor(key, ip, port)
		local function closeManual()
			if self.manualEntry then self.manualEntry.window:hide() end
		end
		if devices.get(self.applet.devices, id) then
			self:_log("manual: " .. id .. " is already in the list")
			closeManual()
			return true
		end
		self:_askDevice({ type = key, host = ip, port = port }, closeManual)
		return true
	end)
end


----------------------------------------------------------------------------
-- One printer

function openPrinter(self, id)
	local dev = devices.get(self.applet.devices, id)
	if not dev then return end
	local w = Window("text_list", dev.name)
	local menu = SimpleMenu("menu")
	w:addWidget(menu)
	local items = {
		{ text = self:_str("PRINTWATCH_RENAME"), sound = "WINDOWSHOW",
		  callback = function() self:_rename(id, w) end },
	}
	if setup.credentialFields(dev.type) then
		items[#items + 1] = { text = self:_str("PRINTWATCH_CREDENTIALS"), sound = "WINDOWSHOW",
			callback = function() self:_credentials(id) end }
		items[#items + 1] = { text = self:_str("PRINTWATCH_CLEAR_CREDENTIALS"),
			callback = function()
				self.applet:setDeviceCredentials(id, setup.clearedCredentials(dev.type))
				self:refresh()
			end }
	end
	items[#items + 1] = { text = self:_str("PRINTWATCH_MOVE_UP"),
		callback = function() self.applet:moveDevice(id, -1); self:refresh() end }
	items[#items + 1] = { text = self:_str("PRINTWATCH_MOVE_DOWN"),
		callback = function() self.applet:moveDevice(id, 1); self:refresh() end }
	items[#items + 1] = { text = self:_str("PRINTWATCH_REMOVE"), sound = "WINDOWSHOW",
		callback = function() self:_confirmRemove(id, w) end }
	menu:setItems(items)
	self:_push(w, menu)
end


function _rename(self, id, printerWindow)
	local dev = devices.get(self.applet.devices, id)
	if not dev then return end
	self:_prompt(self:_str("PRINTWATCH_RENAME"), dev.name or "", "text", function(text)
		local name = trim(text)
		if name == "" then return false end
		self.applet:renameDevice(id, name)
		printerWindow:setTitle(name)
		self:refresh()
		return true
	end)
end


-- PrusaLink API key (or, without one, username and password), or the
-- OctoPrint API key. The username and key are prefilled with what is
-- stored; the password never is (it would show in plain text): an empty
-- password keeps the stored one. An empty username or key clears them;
-- Clear credentials clears all.
function _credentials(self, id)
	local dev = devices.get(self.applet.devices, id)
	local fields = dev and setup.credentialFields(dev.type)
	if not fields then return end
	local answers = {}
	local ask
	ask = function(i)
		local k = fields[i]
		if not k then
			self.applet:setDeviceCredentials(id, setup.editedCredentials(dev.type, answers))
			return
		end
		if setup.skipField(dev.type, k, answers) then return ask(i + 1) end
		local token = promptToken(dev.type, k)
		local initial = ""
		if k ~= "pass" and type(dev[k]) == "string" then initial = dev[k] end
		self:_prompt(self:_str(token, dev.name or dev.host), initial, k == "pass" and "secret" or "text",
				function(text)
			answers[k] = trim(text)
			ask(i + 1)
			return true
		end)
	end
	ask(1)
end


function _confirmRemove(self, id, printerWindow)
	local dev = devices.get(self.applet.devices, id)
	if not dev then return end
	local w = ContextMenuWindow(self:_str("PRINTWATCH_REMOVE_CONFIRM", dev.name or id))
	local menu = SimpleMenu("menu")
	menu:setItems({
		{ text = self:_str("PRINTWATCH_CANCEL"), sound = "WINDOWHIDE",
		  callback = function() w:hide() end },
		{ text = self:_str("PRINTWATCH_REMOVE"),
		  callback = function()
			self.applet:removeDevice(id)
			w:hide()
			printerWindow:hide()
			self:refresh()
		  end },
	})
	w:addWidget(menu)
	self:_push(w, menu)
end


----------------------------------------------------------------------------
-- Debug commands (settings.debug only; see the header)

function _top(self)
	return self.entries[#self.entries]
end


function _itemText(item)
	return tostring(item.text)
end


function debugCommand(self, w)
	local top = self:_top()
	local verb = w[2]
	local arg = table.concat(w, " ", 3)
	if verb == "list" then
		if not top then return self:_log("debug: no settings window") end
		local title = top.window:getTitle()
		self:_log("debug: window " .. tostring(title) .. (top.prompt and (" prompt " .. top.prompt.kind) or ""))
		if top.menu then
			for i, item in ipairs(top.menu.items or {}) do
				local check = item.check and (item.check:isSelected() and " [x]" or " [ ]") or ""
				self:_log(string.format("debug:   %d %s%s style=%s", i, _itemText(item), check,
					tostring(item.style)))
			end
		end
	elseif verb == "pick" then
		if not (top and top.menu) then return self:_log("debug: no menu on top") end
		local want = string.lower(arg)
		for _, item in ipairs(top.menu.items or {}) do
			if want ~= "" and string.find(string.lower(_itemText(item)), want, 1, true) then
				self:_log("debug: pick " .. _itemText(item))
				if item.check then
					local c = item.check
					c:setSelected(not c:isSelected())
					if c.closure then c.closure(c, c:isSelected()) end
				elseif item.callback then
					item.callback(nil, item)
				else
					self:_log("debug: item has no action")
				end
				return
			end
		end
		self:_log("debug: no item matching " .. arg)
	elseif verb == "input" or verb == "clear" then
		if not (top and top.prompt) then return self:_log("debug: no prompt on top") end
		-- no text: submit what the field holds (the prefilled value)
		local text = arg
		if verb == "clear" then
			top.prompt.input:setValue("")
		elseif arg ~= "" then
			top.prompt.input:setValue(arg)
		else
			local v = top.prompt.input:getValue()
			if type(v) == "table" and v.getValue then text = v:getValue() else text = tostring(v) end
		end
		local ok = top.prompt.submit(text)
		local shown = text
		if top.prompt.kind == "secret" then shown = (arg == "" and "(empty)" or "(hidden)") end
		self:_log("debug: input '" .. shown .. "'" .. (ok and " accepted" or " refused"))
	elseif verb == "back" then
		if top then top.window:hide() end
	elseif verb == "close" then
		for i = #self.entries, 1, -1 do
			local e = self.entries[i]
			if e then e.window:hide(Window.transitionNone) end
		end
	else
		self:_log("debug: unknown set command")
	end
end
