-- PrintWatch meta: registers the home menu item and loads the applet at boot
-- so polling runs in the background.

local oo            = require("loop.simple")

local AppletMeta    = require("jive.AppletMeta")

local appletManager = appletManager
local jiveMain      = jiveMain


module(...)
oo.class(_M, AppletMeta)


function jiveVersion(meta)
	return 1, 1
end


function defaultSettings(meta)
	return {
		printers = {},
		events = {},
	}
end


function registerApplet(meta)
	-- Home > "Printers" opens the hero and strip view.
	jiveMain:addItem(meta:menuItem("appletPrintWatch", "home", "PRINTWATCH_PRINTERS",
		function(applet, ...) applet:openPrinters(...) end, 60))
	-- Settings > "Printers": find, add and manage printers (settingsui.lua).
	jiveMain:addItem(meta:menuItem("appletPrintWatchSettings", "settings", "PRINTWATCH_SETTINGS",
		function(applet, ...) applet:openSettings(...) end, 100))
end


function configureApplet(meta)
	-- resident applet (like AlarmSnooze): start polling at boot
	appletManager:loadApplet("PrintWatch")
end
