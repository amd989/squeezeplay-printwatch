local devices = require("applets.PrintWatch.touchkit_devices")

local function mk3()
  local list = {}
  devices.add(list, { type = "moonraker", host = "10.0.0.1", port = 7125, name = "a" })
  devices.add(list, { type = "mariner", host = "10.0.0.2", port = 5000, name = "b" })
  devices.add(list, { type = "octoprint", host = "10.0.0.3", port = 80, name = "c" })
  return list
end

local function names(list)
  local out = {}
  for i, d in ipairs(list) do out[i] = d.name end
  return out
end

return {
  test_id_for = function(T)
    T.eq(devices.idFor("moonraker", "192.0.2.93", 7125), "moonraker:192.0.2.93:7125")
  end,
  test_add_dedupes = function(T)
    local list = {}
    local d1, new1 = devices.add(list, { type = "moonraker", host = "192.0.2.93", port = 7125, name = "voron" })
    local d2, new2 = devices.add(list, { type = "moonraker", host = "192.0.2.93", port = 7125, name = "other" })
    T.eq(new1, true); T.eq(new2, false); T.eq(#list, 1); T.eq(d2.name, "voron")
    T.eq(d1.id, "moonraker:192.0.2.93:7125"); T.ok(d1 == d2)
  end,
  test_get_unknown = function(T)
    T.eq(devices.get(mk3(), "nope"), nil)
    T.eq(devices.get(mk3(), "mariner:10.0.0.2:5000").name, "b")
  end,
  test_rename = function(T)
    local list = mk3()
    devices.rename(list, "mariner:10.0.0.2:5000", "bee")
    T.eq(names(list), { "a", "bee", "c" })
    devices.rename(list, "missing", "x")
    T.eq(names(list), { "a", "bee", "c" })
  end,
  test_set_credentials = function(T)
    local list = mk3()
    local id = "octoprint:10.0.0.3:80"
    devices.setCredentials(list, id, { apikey = "K", user = "u" })
    local d = devices.get(list, id)
    T.eq(d.apikey, "K"); T.eq(d.user, "u"); T.eq(d.name, "c")
    devices.setCredentials(list, id, { apikey = false })
    T.eq(d.apikey, nil, "false clears"); T.eq(d.user, "u")
    devices.setCredentials(list, "missing", { apikey = "Z" })
    T.eq(#list, 3)
  end,
  test_remove = function(T)
    local list = mk3()
    devices.remove(list, "mariner:10.0.0.2:5000")
    T.eq(names(list), { "a", "c" })
    devices.remove(list, "missing")
    T.eq(names(list), { "a", "c" })
  end,
  test_move_clamps = function(T)
    local list = mk3()
    devices.move(list, "moonraker:10.0.0.1:7125", -1)
    T.eq(names(list), { "a", "b", "c" })
    devices.move(list, "octoprint:10.0.0.3:80", 1)
    T.eq(names(list), { "a", "b", "c" })
    devices.move(list, "moonraker:10.0.0.1:7125", 1)
    T.eq(names(list), { "b", "a", "c" })
    devices.move(list, "moonraker:10.0.0.1:7125", 5)
    T.eq(names(list), { "b", "c", "a" })
    devices.move(list, "moonraker:10.0.0.1:7125", -9)
    T.eq(names(list), { "a", "b", "c" })
    devices.move(list, "missing", 1)
    T.eq(names(list), { "a", "b", "c" })
  end,
}
