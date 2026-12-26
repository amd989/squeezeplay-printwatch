-- Pure helpers behind the settings UI (applets/PrintWatch/setup.lua).
local setup = require("applets.PrintWatch.setup")

local BACKENDS = {
  moonraker = require("applets.PrintWatch.backends.moonraker"),
  prusalink = require("applets.PrintWatch.backends.prusalink"),
  octoprint = require("applets.PrintWatch.backends.octoprint"),
  mariner   = require("applets.PrintWatch.backends.mariner"),
}

-- a fake http.request: records the options, answers later through `answer`
local function fakeHttp()
  local calls = {}
  local function request(o, cb) calls[#calls + 1] = { o = o, cb = cb } end
  return calls, request
end

local function decode(s)
  if s == '{"a":1}' then return { a = 1 } end
  if s == "[1]" then return { 1 } end
  error("bad json")
end

return {
  test_probes_flattened_in_order = function(T)
    local p = setup.probes(BACKENDS)
    local got = {}
    for i, x in ipairs(p) do got[i] = x.type .. ":" .. x.port .. x.path end
    T.eq(got, {
      "moonraker:7125/printer/info",
      "prusalink:80/api/v1/info",
      "octoprint:80/api/version",
      "octoprint:5000/api/version",
      "mariner:5000/api/print_status",
    })
    T.ok(type(p[1].match) == "function")
  end,

  test_probes_skip_missing_backend = function(T)
    local p = setup.probes({ mariner = BACKENDS.mariner })
    T.eq(#p, 1)
    T.eq(p[1].type, "mariner")
  end,

  test_scan_request_200_decodes_json = function(T)
    local calls, request = fakeHttp()
    local req = setup.scanRequest(request, decode, 1.5)
    local got
    req("192.0.2.5", 7125, "/printer/info", function(...) got = { ... } end)
    T.eq(calls[1].o.host, "192.0.2.5")
    T.eq(calls[1].o.port, 7125)
    T.eq(calls[1].o.path, "/printer/info")
    T.eq(calls[1].o.timeout, 1.5)
    T.eq(calls[1].o.close, true, "one-off socket")
    calls[1].cb(200, '{"a":1}', { server = "x" }, nil)
    T.eq(got[1], 200)
    T.eq(got[2], { a = 1 })
    T.eq(got[3], { server = "x" })
  end,

  test_scan_request_bad_json_and_non200 = function(T)
    local calls, request = fakeHttp()
    local req = setup.scanRequest(request, decode, 1.5)
    local got = {}
    req("h", 80, "/a", function(...) got[#got + 1] = { ... } end)
    req("h", 80, "/b", function(...) got[#got + 1] = { ... } end)
    req("h", 80, "/c", function(...) got[#got + 1] = { ... } end)
    calls[1].cb(200, "<html>", {}, nil)
    calls[2].cb(401, nil, { ["www-authenticate"] = "Digest x" }, "HTTP/1.1 401 Unauthorized")
    calls[3].cb(200, "[1]", nil, nil)
    T.eq(got[1][1], 200); T.eq(got[1][2], nil, "undecodable body is nil")
    T.eq(got[2][1], 401); T.eq(got[2][2], nil)
    T.eq(got[2][3]["www-authenticate"], "Digest x")
    T.eq(got[3][2], { 1 })
    T.eq(got[3][3], {}, "headers always a table")
  end,

  test_scan_request_failures_map_to_reasons = function(T)
    local calls, request = fakeHttp()
    local req = setup.scanRequest(request, decode, 1.5)
    local got = {}
    req("h", 80, "/a", function(...) got[#got + 1] = { ... } end)
    req("h", 80, "/b", function(...) got[#got + 1] = { ... } end)
    req("h", 80, "/c", function(...) got[#got + 1] = { ... } end)
    calls[1].cb(nil, nil, {}, "timeout")
    calls[2].cb(nil, nil, {}, "connection refused")
    calls[3].cb(nil, nil, {}, nil)
    T.eq(got[1], { nil, "timeout" })
    T.eq(got[2][1], nil); T.eq(got[2][2], "connection refused")
    T.eq(got[3][1], nil); T.eq(got[3][2], "error")
  end,

  test_scan_request_throwing_request = function(T)
    local req = setup.scanRequest(function() error("boom") end, decode, 1.5)
    local got
    req("h", 80, "/a", function(...) got = { ... } end)
    T.eq(got[1], nil)
    T.ok(type(got[2]) == "string" and got[2] ~= "timeout")
  end,

  test_default_name_hostname_first = function(T)
    T.eq(setup.defaultName({ type = "moonraker", host = "192.0.2.93", hostname = "voron" }), "voron")
    T.eq(setup.defaultName({ type = "moonraker", host = "192.0.2.93", hostname = "  voron \n" }), "voron")
  end,

  test_default_name_type_and_octet = function(T)
    T.eq(setup.defaultName({ type = "mariner", host = "192.0.2.59" }), "Mariner 59")
    T.eq(setup.defaultName({ type = "prusalink", host = "192.0.2.94", hostname = "" }), "PrusaLink 94")
    T.eq(setup.defaultName({ type = "octoprint", host = "10.0.0.7", hostname = 5 }), "OctoPrint 7")
    T.eq(setup.defaultName({ type = "weird", host = "printer.local" }), "weird printer.local")
  end,

  test_label = function(T)
    T.eq(setup.label({ type = "moonraker", host = "192.0.2.93", port = 7125, hostname = "voron" }, 7125),
      "voron (Moonraker, 192.0.2.93)")
    T.eq(setup.label({ type = "octoprint", host = "192.0.2.9", port = 5000 }, 80),
      "OctoPrint 9 (OctoPrint, 192.0.2.9:5000)")
  end,

  test_parse_ip = function(T)
    T.eq(setup.parseIp("192.0.2.93"), "192.0.2.93")
    T.eq(setup.parseIp(" 192.000.002.093 "), "192.0.2.93")
    T.eq(setup.parseIp("192.0.2"), nil)
    T.eq(setup.parseIp("192.0.2.256"), nil)
    T.eq(setup.parseIp("192.0.2.9.1"), nil)
    T.eq(setup.parseIp("192.0..1"), nil)
    T.eq(setup.parseIp("a.b.c.d"), nil)
    T.eq(setup.parseIp("0.0.0.0"), nil)
    T.eq(setup.parseIp(""), nil)
    T.eq(setup.parseIp(nil), nil)
  end,

  test_parse_port = function(T)
    T.eq(setup.parsePort("7125"), 7125)
    T.eq(setup.parsePort(" 80 "), 80)
    T.eq(setup.parsePort(5000), 5000)
    T.eq(setup.parsePort("0"), nil)
    T.eq(setup.parsePort("65536"), nil)
    T.eq(setup.parsePort("8o"), nil)
    T.eq(setup.parsePort(""), nil)
    T.eq(setup.parsePort("1.5"), nil)
  end,

  test_ifconfig_ip = function(T)
    local busybox = "wlan0     Link encap:Ethernet  HWaddr 00:04:20:00:00:01  \n"
      .. "          inet addr:192.0.2.86  Bcast:192.0.2.255  Mask:255.255.255.0\n"
    T.eq(setup.ifconfigIp(busybox), "192.0.2.86")
    T.eq(setup.ifconfigIp("eth0  Link encap:Ethernet\n  BROADCAST MULTICAST  MTU:1500\n"), nil)
    T.eq(setup.ifconfigIp("    inet 10.1.2.3  netmask 255.0.0.0\n"), "10.1.2.3")
    T.eq(setup.ifconfigIp(nil), nil)
  end,

  test_credential_fields = function(T)
    T.eq(setup.credentialFields("prusalink"), { "apikey", "user", "pass" })
    T.eq(setup.credentialFields("octoprint"), { "apikey" })
    T.eq(setup.credentialFields("moonraker"), nil)
    T.eq(setup.credentialFields("mariner"), nil)
  end,

  test_credentials_from_answers = function(T)
    T.eq(setup.credentials("prusalink", { apikey = "", user = "maker", pass = "p" }),
         { apikey = false, user = "maker", pass = "p" })
    -- no username: no credentials at all (the password is not kept)
    T.eq(setup.credentials("prusalink", { apikey = "", user = "", pass = "p" }),
         { apikey = false, user = false, pass = false })
    -- an API key replaces the username and password
    T.eq(setup.credentials("prusalink", { apikey = "K", user = "maker", pass = "p" }),
         { apikey = "K", user = false, pass = false })
    T.eq(setup.credentials("octoprint", { apikey = "" }), { apikey = false })
    T.eq(setup.credentials("octoprint", { apikey = "K" }), { apikey = "K" })
  end,

  test_results_sorted_and_marked = function(T)
    local list = { { id = "moonraker:192.0.2.93:7125" } }
    local results = {}
    setup.addResult(results, { type = "mariner", host = "192.0.2.59", port = 5000 }, list)
    setup.addResult(results, { type = "moonraker", host = "192.0.2.93", port = 7125, hostname = "voron" }, list)
    setup.addResult(results, { type = "moonraker", host = "192.0.2.20", port = 7125, hostname = "mk3" }, list)
    -- a second report of the same printer is ignored
    T.eq(setup.addResult(results, { type = "mariner", host = "192.0.2.59", port = 5000 }, list), nil)
    local got = {}
    for i, r in ipairs(results) do got[i] = r.host .. (r.added and "+" or "") end
    T.eq(got, { "192.0.2.20", "192.0.2.59", "192.0.2.93+" })
    T.eq(results[1].id, "moonraker:192.0.2.20:7125")
  end,

  test_mark_added = function(T)
    local results = {}
    setup.addResult(results, { type = "mariner", host = "192.0.2.59", port = 5000 }, {})
    T.eq(results[1].added, false)
    setup.markAdded(results, { { id = "mariner:192.0.2.59:5000" } })
    T.eq(results[1].added, true)
    setup.markAdded(results, {})
    T.eq(results[1].added, false)
  end,

  -- Minor 1: the Credentials password prompt is empty; an empty answer
  -- keeps the stored password, an empty username clears both
  test_edited_credentials = function(T)
    T.eq(setup.editedCredentials("prusalink", { apikey = "", user = "maker", pass = "" }),
         { apikey = false, user = "maker" })
    T.eq(setup.editedCredentials("prusalink", { apikey = "", user = "maker", pass = "new" }),
         { apikey = false, user = "maker", pass = "new" })
    T.eq(setup.editedCredentials("prusalink", { apikey = "", user = "", pass = "" }),
         { apikey = false, user = false, pass = false })
    -- switching to an API key drops the stored username and password
    T.eq(setup.editedCredentials("prusalink", { apikey = "K" }),
         { apikey = "K", user = false, pass = false })
    T.eq(setup.editedCredentials("octoprint", { apikey = "" }), { apikey = false })
    T.eq(setup.editedCredentials("octoprint", { apikey = "K" }), { apikey = "K" })
  end,
  test_cleared_credentials = function(T)
    T.eq(setup.clearedCredentials("prusalink"), { apikey = false, user = false, pass = false })
    T.eq(setup.clearedCredentials("octoprint"), { apikey = false })
    T.eq(setup.clearedCredentials("moonraker"), {})
  end,
  -- which credential prompts to skip, given the answers so far
  test_skip_field = function(T)
    -- a PrusaLink API key means no username or password prompt
    T.eq(setup.skipField("prusalink", "user", { apikey = "K" }), true)
    T.eq(setup.skipField("prusalink", "pass", { apikey = "K" }), true)
    -- no key: ask the username, then the password only if there is one
    T.eq(setup.skipField("prusalink", "user", { apikey = "" }), false)
    T.eq(setup.skipField("prusalink", "pass", { apikey = "", user = "" }), true)
    T.eq(setup.skipField("prusalink", "pass", { apikey = " ", user = "maker" }), false)
    T.eq(setup.skipField("prusalink", "apikey", {}), false)
    T.eq(setup.skipField("octoprint", "apikey", {}), false)
  end,
}
