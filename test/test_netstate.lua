local netstate = require("applets.PrintWatch.touchkit.netstate")

local ROUTE = "Iface\tDestination\tGateway\nwlan0\t00000000\t0101A8C0\n"
local W = "/sys/class/net/wlan0/carrier"
local E = "/sys/class/net/eth0/carrier"

local function reader(files)
  return function(path) return files[path] end
end

return {
  test_route = function(T)
    T.eq(netstate.parseRoute("Iface\tDestination\tGateway\nwlan0\t00000000\t0101A8C0\n"), true)
    T.eq(netstate.parseRoute("Iface\tDestination\tGateway\nwlan0\t0001A8C0\t00000000\n"), false)
    T.eq(netstate.parseRoute(""), false)
  end,
  test_online = function(T)
    T.eq(netstate.online(reader{ [W] = "1\n", ["/proc/net/route"] = ROUTE }), true)
    T.eq(netstate.online(reader{ [W] = "0\n", ["/proc/net/route"] = ROUTE }), false)
    T.eq(netstate.online(reader{ [W] = "1\n" }), false)
    T.eq(netstate.online(reader{}), false)
  end,
  test_online_eth0_used_when_wlan0_exists = function(T)
    T.eq(netstate.online(reader{ [W] = "0\n", [E] = "1\n", ["/proc/net/route"] = ROUTE }), true)
  end,
  test_simulated_offline_needs_debug = function(T)
    T.eq(netstate.simulatedOffline(true, 100, 50), true)
    T.eq(netstate.simulatedOffline(false, 100, 50), false, "debug off: inert")
    T.eq(netstate.simulatedOffline(nil, 100, 50), false, "debug unset: inert")
    T.eq(netstate.simulatedOffline(true, 100, 100), false, "expired")
    T.eq(netstate.simulatedOffline(true, nil, 50), false, "never set")
  end,
  test_online_operstate_ignored = function(T)
    T.eq(netstate.online(reader{
      [W] = "1\n", ["/sys/class/net/wlan0/operstate"] = "dormant\n",
      ["/proc/net/route"] = ROUTE }), true)
  end,
}
