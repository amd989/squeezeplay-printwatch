local fmt = require("applets.PrintWatch.touchkit_fmt")

return {
  test_duration = function(T)
    T.eq(fmt.duration(4320), "1h 12m"); T.eq(fmt.duration(540), "9m")
    T.eq(fmt.duration(30), "<1m"); T.eq(fmt.duration(3600), "1h 0m"); T.eq(fmt.duration(nil), nil)
  end,
  test_clock_invalid = function(T) T.eq(fmt.clock(0), nil) end,
  test_clock = function(T)
    local t = os.time{year=2026, month=12, day=15, hour=14, min=35}
    T.eq(fmt.clock(t), "14:35")
  end,
  test_ellipsize_ascii = function(T)
    T.eq(fmt.ellipsize("benchy_0.2mm_PLA.gcode", 30), "benchy_0.2mm_PLA.gcode")
    T.eq(fmt.ellipsize("abcdefghij", 8), "abcde...")
  end,
  test_ellipsize_utf8 = function(T)
    local s = "dr\195\182ssel_m\195\188tze_\226\130\172_holder.gcode" -- multibyte chars
    local out = fmt.ellipsize(s, 10)
    T.eq(out, "dr\195\182ssel...")   -- 7 chars + "..." = 10 characters
  end,
  test_one_line = function(T)
    T.eq(fmt.oneLine("a\nb"), "a b"); T.eq(fmt.oneLine("a\r\n\n\tb\0c\127d"), "a b c d")
    T.eq(fmt.oneLine("a\n"), "a"); T.eq(fmt.oneLine("  a  b "), "  a  b ")
    T.eq(fmt.oneLine("dr\195\182ssel \"x\" \\"), "dr\195\182ssel \"x\" \\")
    T.eq(fmt.oneLine(nil), nil); T.eq(fmt.oneLine(false), false); T.eq(fmt.oneLine(7), 7)
  end,
}
