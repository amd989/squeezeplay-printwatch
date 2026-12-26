local hero = require("applets.PrintWatch.hero")

local function S(state) return { state = state } end

return {
  test_hero_rotates_every_10s = function(T)
    local order = { "a", "b", "c" }
    local st = { a = S("printing"), b = S("idle"), c = S("paused") }
    local h = {}
    T.eq(hero.pick(order, st, 0, h), "a")
    T.eq(hero.pick(order, st, 9, h), "a")
    T.eq(hero.pick(order, st, 10, h), "c")
    T.eq(hero.pick(order, st, 19, h), "c")
    T.eq(hero.pick(order, st, 20, h), "a")
  end,
  test_hero_single_active_stays = function(T)
    local order = { "a", "b" }
    local st = { a = S("idle"), b = S("attention") }
    local h = {}
    T.eq(hero.pick(order, st, 0, h), "b")
    T.eq(hero.pick(order, st, 10, h), "b")
    T.eq(hero.pick(order, st, 25, h), "b")
  end,
  test_hero_moves_on_when_current_stops = function(T)
    local order = { "a", "b", "c" }
    local st = { a = S("printing"), b = S("printing"), c = S("printing") }
    local h = {}
    T.eq(hero.pick(order, st, 0, h), "a")
    T.eq(hero.pick(order, st, 10, h), "b")
    st.b = S("complete")
    T.eq(hero.pick(order, st, 12, h), "c")
    T.eq(hero.pick(order, st, 21, h), "c")
    T.eq(hero.pick(order, st, 22, h), "a")
  end,
  test_hero_pin_30s = function(T)
    local order = { "a", "b", "c" }
    local st = { a = S("printing"), b = S("idle"), c = S("printing") }
    local h = {}
    T.eq(hero.pick(order, st, 0, h), "a")
    hero.pin(h, "b", 5)
    T.eq(h.pinnedUntil, 35)
    T.eq(hero.pick(order, st, 5, h), "b")
    T.eq(hero.pick(order, st, 20, h), "b")
    T.eq(hero.pick(order, st, 34, h), "b")
    local after = hero.pick(order, st, 35, h)
    T.ok(after == "a" or after == "c", "rotation resumes after the pin, got " .. tostring(after))
    T.eq(h.pinned, nil)
  end,
  test_hero_pin_active_then_rotation_resumes = function(T)
    local order = { "a", "b" }
    local st = { a = S("printing"), b = S("printing") }
    local h = {}
    T.eq(hero.pick(order, st, 0, h), "a")
    hero.pin(h, "b", 1)
    T.eq(hero.pick(order, st, 11, h), "b")
    T.eq(hero.pick(order, st, 30, h), "b")
    T.eq(hero.pick(order, st, 31, h), "a")
  end,
  test_hero_nil_when_idle = function(T)
    local order = { "a", "b" }
    local st = { a = S("idle"), b = S("error") }
    local h = {}
    T.eq(hero.pick(order, st, 0, h), nil)
    T.eq(hero.pick({}, {}, 0, {}), nil)
    T.eq(hero.pick(order, {}, 0, {}), nil)
  end,
  test_hero_idle_pinned_until_expiry = function(T)
    local order = { "a", "b" }
    local st = { a = S("idle"), b = S("error") }
    local h = {}
    hero.pin(h, "b", 100)
    T.eq(hero.pick(order, st, 100, h), "b")
    T.eq(hero.pick(order, st, 129, h), "b")
    T.eq(hero.pick(order, st, 130, h), nil)
  end,

  -- Important 1: the applet's predicate leaves out a printer that stopped
  -- answering (events.wantActive)
  test_hero_custom_active = function(T)
    local order = { "a", "b" }
    local st = { a = { state = "printing", reachable = false }, b = S("printing") }
    local h = {}
    local function on(id, s) return s.reachable ~= false and s.state == "printing" end
    T.eq(hero.pick(order, st, 0, h, on), "b")
    T.eq(hero.pick(order, st, 10, h, on), "b")
    st.b = S("idle")
    T.eq(hero.pick(order, st, 20, h, on), nil)
    -- without a predicate the state alone decides
    T.eq(hero.pick(order, st, 30, {}), "a")
  end,
}
