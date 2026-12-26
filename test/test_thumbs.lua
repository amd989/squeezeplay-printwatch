local thumbs = require("applets.PrintWatch.thumbs")

local function E(url, w, h) return { url = url, w = w, h = h } end

return {
  test_choose_largest_that_fits = function(T)
    local list = { E("small", 32, 32), E("big", 300, 300) }
    T.eq(thumbs.choose(list, 170, 170).url, "small")
    list = { E("a", 300, 300), E("b", 400, 300) }
    T.eq(thumbs.choose(list, 300, 300).url, "a")
    list = { E("a", 32, 32), E("b", 160, 120), E("c", 120, 160), E("d", 400, 300) }
    T.eq(thumbs.choose(list, 170, 170).url, "b")
  end,
  test_choose_smallest_when_all_bigger = function(T)
    local list = { E("big", 400, 300), E("mid", 300, 300) }
    T.eq(thumbs.choose(list, 170, 170).url, "mid")
  end,
  test_choose_unsized_after_sized = function(T)
    T.eq(thumbs.choose({ E("u"), E("s", 32, 32) }, 170, 170).url, "s")
    T.eq(thumbs.choose({ E("u"), E("big", 400, 400) }, 170, 170).url, "big")
    T.eq(thumbs.choose({ E("u1"), E("u2") }, 170, 170).url, "u1")
    T.eq(thumbs.choose({ E("half", 300, nil), E("s", 32, 32) }, 170, 170).url, "s")
  end,
  test_choose_empty = function(T)
    T.eq(thumbs.choose(nil, 170, 170), nil)
    T.eq(thumbs.choose({}, 170, 170), nil)
    T.eq(thumbs.choose({ { w = 32, h = 32 } }, 170, 170), nil)
  end,
  test_for_hero_prefers_large = function(T)
    local list = { E("small", 32, 32), E("big", 300, 300) }
    T.eq(thumbs.forHero(list).url, "big")
    T.eq(thumbs.forHero({ E("s", 32, 32), E("w", 400, 300), E("h", 600, 600) }).url, "w")
    T.eq(thumbs.forHero({ E("huge", 800, 600) }).url, "huge")
    T.eq(thumbs.forHero(nil), nil)
  end,
  test_request_relative_url = function(T)
    local dev = { id = "d", host = "192.0.2.94", port = 80, user = "u", pass = "p" }
    local o = thumbs.requestFor(dev, "/thumb/l/x.png", { ["X-Api-Key"] = "k" })
    T.eq(o.host, "192.0.2.94")
    T.eq(o.port, 80)
    T.eq(o.path, "/thumb/l/x.png")
    T.eq(o.https, false)
    T.eq(o.headers, { ["X-Api-Key"] = "k" })
    T.eq(o.auth, { type = "digest", user = "u", pass = "p" })
    -- no credentials, no headers
    o = thumbs.requestFor({ host = "h", port = 7125 }, "/server/files/gcodes/a.png")
    T.eq(o.auth, nil)
    T.eq(o.headers, {})
  end,
  test_request_absolute_url = function(T)
    local dev = { host = "192.0.2.30", port = 80, user = "u", pass = "p" }
    local o = thumbs.requestFor(dev, "http://192.0.2.30:8080/plugin/thumb.png?x=1", { A = "1" })
    T.eq(o.host, "192.0.2.30")
    T.eq(o.port, 8080)
    T.eq(o.path, "/plugin/thumb.png?x=1")
    T.eq(o.https, false)
    T.eq(o.headers, { A = "1" })
    T.eq(o.auth, { type = "digest", user = "u", pass = "p" })
    -- default ports, no path
    o = thumbs.requestFor(dev, "https://cdn.example/t.png")
    T.eq({ o.host, o.port, o.path, o.https }, { "cdn.example", 443, "/t.png", true })
    o = thumbs.requestFor(dev, "HTTP://other")
    T.eq({ o.host, o.port, o.path, o.https }, { "other", 80, "/", false })
    -- another host never gets the printer's credentials or headers
    o = thumbs.requestFor(dev, "http://other:80/t.png", { ["X-Api-Key"] = "k" })
    T.eq(o.auth, nil)
    T.eq(o.headers, {})
  end,
  test_fit_zoom = function(T)
    T.near(thumbs.fitZoom(300, 300, 170, 170), 170 / 300, 1e-9)
    T.near(thumbs.fitZoom(400, 300, 170, 170), 170 / 400, 1e-9)
    T.eq(thumbs.fitZoom(170, 100, 170, 170), 1)
    T.near(thumbs.fitZoom(32, 32, 170, 170), 170 / 32, 1e-9)
  end,
}
