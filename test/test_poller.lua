local poller = require("applets.PrintWatch.touchkit.poller")

return {
  test_due_and_inflight = function(T)
    local p = poller.new{ intervalFor = function() return 5 end }; p:add("a", 0)
    T.eq(p:due(0), {"a"}); T.eq(p:due(1), {}); p:done("a", true, 1)
    T.eq(p:due(5), {}); T.eq(p:due(6), {"a"})
  end,
  test_interval_switch = function(T)
    local iv = 30
    local p = poller.new{ intervalFor = function() return iv end }; p:add("a", 0)
    T.eq(p:due(0), {"a"}); p:done("a", true, 0)
    T.eq(p:due(10), {})
    iv = 5
    T.eq(p:due(10), {"a"})
    p:done("a", true, 10)
    T.eq(p:due(14), {}); T.eq(p:due(15), {"a"})
  end,
  test_unreachable = function(T)
    local p = poller.new{ intervalFor = function() return 5 end }; p:add("a", 0)
    p:due(0); p:done("a", true, 0); p:due(5); p:done("a", false, 5)
    T.eq(p:unreachableFor("a", 65), 65)
  end,
  test_unreachable_ok_and_before_success = function(T)
    local p = poller.new{ intervalFor = function() return 5 end }; p:add("a", 100)
    T.eq(p:unreachableFor("a", 130), 30)
    p:due(100); p:done("a", true, 101)
    T.eq(p:unreachableFor("a", 150), 0)
  end,
  test_expire_stuck = function(T)
    local p = poller.new{ intervalFor = function() return 5 end }; p:add("a", 0)
    T.eq(p:due(0), {"a"})
    p:expire(10, 15); T.eq(p:due(10), {})
    p:expire(20, 15)
    T.eq(p:due(20), {"a"})
    T.eq(p:unreachableFor("a", 20), 20)
  end,
  test_remove_and_order = function(T)
    local p = poller.new{ intervalFor = function() return 5 end }
    p:add("a", 0); p:add("b", 0); p:add("c", 0)
    T.eq(p:due(0), {"a", "b", "c"})
    p:remove("b"); p:done("a", true, 1); p:done("c", true, 1)
    T.eq(p:due(6), {"a", "c"})
  end,
  test_add_requires_now = function(T)
    local p = poller.new{ intervalFor = function() return 5 end }
    T.eq(pcall(function() p:add("a") end), false)
    T.eq(pcall(function() p:add("a", "x") end), false)
    T.eq(pcall(function() p:add("a", 0) end), true)
  end,
}
