-- Fake Moonraker printer for device checks of the PrintWatch view.
--
-- Runs on the Touch with the test interpreter (LuaSocket from
-- /usr/share/lua/5.1 and /usr/lib/lua/5.1):
--   echo "printing 0.42 benchy_0.2mm_PLA.gcode" > /tmp/fake_state
--   /tmp/lua /tmp/fake_printer.lua [png] &
-- Serves 127.0.0.1:7199 with the endpoints the moonraker backend requests.
-- /tmp/fake_state holds "<print_stats state> <progress 0..1> <file>" and is
-- read on every request. States: printing, paused, complete, cancelled,
-- standby, error (print_stats.state), or "shutdown" (webhooks error).
-- Progress and file may be left out: the last ones given are kept
-- ("complete" alone means progress 1). Two states take text instead:
--   paused runout     paused with the "runout" filament sensor empty
--   error <message>   print_stats error with that message
-- A new job id (fake0001, fake0002, ...) starts each time the state turns
-- to printing from a state that is not printing or paused; the counter and
-- the last state live in /tmp/fake_job, so a restarted fake keeps them.
-- The file's metadata lists one 300x300 thumbnail, served from the png
-- argument (default /tmp/benchy_300.png). One line per request goes to
-- /tmp/fake_printer.log. Keep-alive, several clients through select.
package.path = "/usr/share/lua/5.1/?.lua;" .. package.path
package.cpath = "/usr/lib/lua/5.1/?.so;" .. package.cpath
local socket = require("socket")

local PORT = 7199
local STATE = "/tmp/fake_state"
local JOB = "/tmp/fake_job"
local LOG = "/tmp/fake_printer.log"
local PNG = arg and arg[1] or "/tmp/benchy_300.png"
local ESTIMATED = 7420   -- seconds, like the benchy fixture

local function readAll(path, mode)
  local f = io.open(path, mode or "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function log(line)
  local f = io.open(LOG, "a")
  if f then f:write(os.date("%H:%M:%S "), line, "\n"); f:close() end
end

-- remembered between requests (and fake restarts, through JOB)
local last = { progress = 0, file = nil }
local job = { n = 0, state = nil }
do
  local n, st = (readAll(JOB) or ""):match("^(%d+)%s*(%S*)")
  job.n, job.state = tonumber(n) or 0, (st ~= "" and st or nil)
end

local function noteJob(st)
  local active = job.state == "printing" or job.state == "paused"
  if st == "printing" and not active then job.n = job.n + 1 end
  if st ~= job.state then
    job.state = st
    local f = io.open(JOB, "w")
    if f then f:write(job.n, " ", st, "\n"); f:close() end
  end
end

-- state, progress, file, extra (runout flag or error message)
local function state()
  local s = readAll(STATE) or ""
  local st, rest = s:match("^%s*(%S+)%s*(.-)%s*$")
  st = st or "standby"
  local extra
  if st == "paused" and rest == "runout" then
    extra = true
  elseif st == "error" and rest ~= "" then
    extra = rest
  else
    local p, file = rest:match("^(%S+)%s*(%S*)")
    if tonumber(p) then last.progress = tonumber(p) end
    if file and file ~= "" then last.file = file end
    if st == "complete" and not tonumber(p) then last.progress = 1 end
  end
  noteJob(st)
  return st, last.progress, last.file, extra
end

local function q(s)
  return '"' .. tostring(s):gsub('[%c"\\]', function(c)
    if c == '"' then return '\\"' elseif c == "\\" then return "\\\\" end
    return string.format("\\u%04x", c:byte())
  end) .. '"'
end

local function urldecode(s)
  return (s:gsub("+", " "):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

local function base(file)
  return (file:match("([^/]+)$") or file):gsub("%.[^.]*$", "")
end

local function route(path)
  local st, progress, file, extra = state()
  local p = path:match("^[^?]*")
  local query = path:match("%?(.*)$") or ""

  if p == "/printer/info" then
    return 200, '{"result": {"state": "ready", "hostname": "fake"}}'
  elseif p == "/printer/objects/list" then
    return 200, '{"result": {"objects": ["webhooks", "print_stats", "virtual_sdcard", "display_status", '
      .. '"filament_switch_sensor runout"]}}'
  elseif p == "/printer/objects/query" then
    local wh, msg = "ready", "Printer is ready"
    local pst = st
    if st == "shutdown" then wh, msg, pst = "shutdown", "fake shutdown", "standby" end
    local active = pst ~= "standby"
    local body = string.format('{"result": {"eventtime": %d, "status": {'
      .. '"webhooks": {"state": %s, "state_message": %s}, '
      .. '"print_stats": {"state": %s, "filename": %s, "print_duration": %d, "message": %s}, '
      .. '"virtual_sdcard": {"progress": %.4f, "is_active": %s}, '
      .. '"display_status": {"message": null, "progress": %.4f}, '
      .. '"filament_switch_sensor runout": {"enabled": true, "filament_detected": %s}}}}',
      os.time(), q(wh), q(msg), q(pst), q(active and file or ""),
      math.floor(progress * ESTIMATED),
      q(pst == "error" and (type(extra) == "string" and extra or "fake error") or ""),
      progress, tostring(pst == "printing"), progress, tostring(not (pst == "paused" and extra == true)))
    return 200, body
  elseif p == "/server/history/list" then
    return 200, '{"result": {"count": 1, "jobs": [{"job_id": "' .. string.format("fake%04d", job.n)
      .. '", "filename": '
      .. q(file or "") .. ', "status": ' .. q(st == "printing" and "in_progress" or st) .. '}]}}'
  elseif p == "/server/files/metadata" then
    local name = urldecode(query:match("filename=([^&]*)") or "")
    if not file or name ~= file then
      return 404, '{"error": {"code": 404, "message": "Metadata not available"}}'
    end
    return 200, string.format('{"result": {"filename": %s, "size": 238000, "estimated_time": %d, '
      .. '"thumbnails": [{"width": 300, "height": 300, "size": 2615, "relative_path": %s}]}}',
      q(name), ESTIMATED, q(".thumbs/" .. base(name) .. "-300x300.png"))
  elseif p:match("^/server/files/gcodes/.*%.png$") then
    local png = readAll(PNG, "rb")
    if not png then return 404, '{"error": "no png"}' end
    return 200, png, "image/png"
  end
  return 404, '{"error": {"code": 404, "message": "Not Found"}}'
end

local function respond(c, path)
  local ok, code, body, ctype = pcall(route, path)
  if not ok then code, body, ctype = 500, '{"error": ' .. q(code) .. '}', nil end
  log(string.format("GET %s -> %d (%d bytes)", path, code, #body))
  local reason = ({ [200] = "OK", [404] = "Not Found", [500] = "Internal Server Error" })[code]
  c:send(string.format("HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %d\r\n"
    .. "Connection: keep-alive\r\n\r\n", code, reason, ctype or "application/json", #body) .. body)
end

local server = assert(socket.bind("127.0.0.1", PORT))
server:settimeout(0)
log("listening on 127.0.0.1:" .. PORT)

local clients = {}
while true do
  local readable = socket.select({ server, unpack(clients) }, nil, 30)
  for _, s in ipairs(readable or {}) do
    if s == server then
      local c = server:accept()
      if c then c:settimeout(2); clients[#clients + 1] = c end
    else
      local line, err = s:receive("*l")
      local path = line and line:match("^GET (%S+) HTTP/1%.%d")
      if path then
        repeat local h = s:receive("*l") until not h or h == ""
        respond(s, path)
      elseif not line or line ~= "" then
        -- closed, timed out, or not a GET: drop the connection
        if line then log("drop: " .. line) end
        s:close()
        for i, c in ipairs(clients) do
          if c == s then table.remove(clients, i); break end
        end
      end
    end
  end
end
