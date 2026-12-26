local digest = require("applets.PrintWatch.touchkit.digest")

return {
  test_parse = function(T)
    local ch = digest.parseChallenge('Digest realm="Printer API", nonce="03464745000000b1", stale=false')
    T.eq(ch.realm, "Printer API"); T.eq(ch.nonce, "03464745000000b1"); T.eq(ch.qop, nil)
  end,
  test_not_digest = function(T) T.eq(digest.parseChallenge('Basic realm="x"'), nil) end,
  test_rfc2617 = function(T)
    local ch = digest.parseChallenge('Digest realm="testrealm@host.com", qop="auth,auth-int", nonce="dcd98b7102dd2f0e8b11d0f600bfb0c093", opaque="5ccc069c403ebaf9f0171e9517f40e41"')
    local h = digest.authorization(ch, "Mufasa", "Circle Of Life", "GET", "/dir/index.html", "0a4f113b", 1)
    T.ok(h:find('response="6629fae49393a05397450978507c4ef1"', 1, true), h)
    T.ok(h:find('nc=00000001', 1, true)); T.ok(h:find('opaque="5ccc069c403ebaf9f0171e9517f40e41"', 1, true))
  end,
  test_no_qop = function(T) -- RFC 2069 style: response = MD5(HA1:nonce:HA2)
    local ch = { realm="Printer API", nonce="abc" }
    local h = digest.authorization(ch, "maker", "pw", "GET", "/api/v1/status", "c", 1)
    T.ok(not h:find("qop=", 1, true)); T.ok(h:find('uri="/api/v1/status"', 1, true))
    T.ok(h:find('response="6aa7bc1420b407011b4df0b0e25b0a5d"', 1, true), h)
  end,
}
