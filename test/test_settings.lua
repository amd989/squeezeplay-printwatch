-- What PrintWatch stores must survive SqueezePlay's settings file. It is
-- written with jive.utils.dumper (strings through %q, which turns a line
-- break into backslash + line break) and read back line by line without the
-- line breaks (AppletManager _loadSettings), so a string with a line break
-- breaks the whole file and every printer and credential is lost.
local dumper = require("jive.utils.dumper")
local events = require("applets.PrintWatch.events")
local devices = require("applets.PrintWatch.touchkit_devices")

local PATH = "/tmp/pwtest_settings.lua"

-- write as AppletManager _storeSettings, read as _loadSettings
local function roundTrip(settings)
  local f = assert(io.open(PATH, "w"))
  f:write(dumper.dump(settings, "settings", true))
  f:close()
  local fh = assert(io.open(PATH))
  local fn, err = load(function() return fh:read() end)
  fh:close()
  os.remove(PATH)
  if not fn then error("settings file does not load: " .. tostring(err), 2) end
  local env = {}
  setfenv(fn, env)
  fn()
  return env.settings
end

-- Klipper's shutdown text (webhooks.state_message)
local KLIPPER = "MCU 'mcu' shutdown: Timer too close\n"
  .. "This often indicates the host computer is overloaded.\n\n"
  .. "Once the underlying issue is corrected, use the\n"
  .. "\"FIRMWARE_RESTART\" command to reset the firmware.\n"
  .. "Printer is shutdown\n"

return {
  test_settings_multiline_message = function(T)
    local store = {}
    local ev = events.new(store)
    ev:observe("a", { state = "printing", jobId = "j1" }, 0, 0, true)
    T.eq(#ev:observe("a", { state = "error", jobId = "j1", message = KLIPPER }, 5, 0, true), 1)
    local back = roundTrip({ printers = { { name = "voron" } }, events = store })
    T.eq(back, { printers = { { name = "voron" } }, events = store })
    T.eq(back.events.open[1].message, "MCU 'mcu' shutdown: Timer too close "
      .. "This often indicates the host computer is overloaded. "
      .. "Once the underlying issue is corrected, use the "
      .. "\"FIRMWARE_RESTART\" command to reset the firmware. "
      .. "Printer is shutdown")
  end,

  -- a job id can be a file name (Mariner, OctoPrint) and is part of the event id
  test_settings_multiline_job_id = function(T)
    local store = {}
    local ev = events.new(store)
    local job = "odd\n\"name\".ctb"
    ev:observe("a", { state = "printing", jobId = job }, 0, 0, true)
    ev.changed = false
    ev:observe("a", { state = "printing", jobId = job }, 1, 0, true)
    T.eq(ev.changed, false, "the same job is not a change")
    local e = ev:observe("a", { state = "error", jobId = job }, 5, 0, true)[1]
    T.eq(roundTrip(store), store, "open")
    ev:dismiss(e.id)
    local back = roundTrip(store)
    T.eq(back, store, "dismissed")
    -- after a restart: the reprint raises again, the dismissed one does not
    local ev2 = events.new(back)
    T.eq(#ev2:observe("a", { state = "error", jobId = job }, 10, 0, true), 0)
    ev2:observe("a", { state = "printing", jobId = job }, 15, 0, true)
    T.eq(#ev2:observe("a", { state = "error", jobId = job }, 20, 0, true), 1)
  end,

  test_settings_multiline_printer = function(T)
    local list = {}
    local d = devices.add(list, { type = "prusalink", host = "192.0.2.21\n", port = 80,
      name = "MK4\n\"left\"", user = "maker\n\"", pass = "p\r\n\"w", apikey = "k\n\"" })
    T.eq(roundTrip(list), list, "added")
    T.eq(d.name, "MK4 \"left\"")
    devices.rename(list, d.id, "MK4\n\"right\"")
    T.eq(roundTrip(list), list, "renamed")
    devices.setCredentials(list, d.id, { user = "a\n\"b", pass = "c\n\"d", apikey = "e\n\"f" })
    T.eq(roundTrip(list), list, "credentials")
  end,

  -- quotes, backslashes and UTF-8 are safe already and stay as they are
  test_settings_plain_text_unchanged = function(T)
    local list = {}
    devices.add(list, { type = "octoprint", host = "192.0.2.22", port = 80,
      name = "dr\195\182ssel \"2\" \\ x", apikey = "a\\b\"c  d" })
    T.eq(list[1].name, "dr\195\182ssel \"2\" \\ x")
    T.eq(list[1].apikey, "a\\b\"c  d")
    T.eq(roundTrip(list), list)
  end,
}
