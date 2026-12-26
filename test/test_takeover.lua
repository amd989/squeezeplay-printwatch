local takeover = require("applets.PrintWatch.touchkit.takeover")

return {
  test_takeover = function(T)
    T.eq(takeover.decide{ ssActive=true, mode="whenStopped", wantView=true }, "show")
    T.eq(takeover.decide{ ssActive=true, mode="whenOff", wantView=true }, "show")
    T.eq(takeover.decide{ ssActive=true, mode="whenPlaying", wantView=true }, "none")
    T.eq(takeover.decide{ ssActive=false, mode="whenStopped", wantView=true }, "none")
    T.eq(takeover.decide{ ssActive=true, mode="whenStopped", wantView=false, viewShown=true }, "hide")
    T.eq(takeover.decide{ ssActive=false, mode="whenPlaying", wantView=false, eventOpen=true }, "show")
    T.eq(takeover.decide{ ssActive=true, mode="whenStopped", wantView=false, viewShown=true, eventOpen=true }, "show")
  end,
  test_takeover_hide_cases = function(T)
    -- music started under the takeover: Now Playing comes back
    T.eq(takeover.decide{ ssActive=true, mode="whenPlaying", wantView=true, viewShown=true }, "hide")
    -- the screensaver closed (owner tapped) and nothing is open
    T.eq(takeover.decide{ ssActive=false, mode="whenStopped", wantView=true, viewShown=true }, "hide")
    -- nothing to show and nothing shown
    T.eq(takeover.decide{ ssActive=true, mode="whenStopped", wantView=false }, "none")
    T.eq(takeover.decide{}, "none")
    -- no mode known (ScreenSavers not loaded): still not whenPlaying
    T.eq(takeover.decide{ ssActive=true, wantView=true }, "show")
  end,
  test_takeover_replace_only_under_screensavers = function(T)
    local SS = { screensaver = true }
    local OVERLAY = { transparent = true, screensaver = false }
    local POPUP = { screensaver = false }
    T.eq(takeover.replaceCovered{ SS }, true)
    T.eq(takeover.replaceCovered{ SS, SS }, true)
    -- the standby "power on" overlay is transparent: nothing to replace
    T.eq(takeover.replaceCovered{ OVERLAY }, false)
    T.eq(takeover.replaceCovered{ OVERLAY, SS }, true)
    -- an alarm or popup on top stays on top
    T.eq(takeover.replaceCovered{ POPUP }, false)
    T.eq(takeover.replaceCovered{ SS, POPUP }, false)
    T.eq(takeover.replaceCovered{ POPUP, SS }, false)
    T.eq(takeover.replaceCovered{}, false)
    T.eq(takeover.replaceCovered(nil), false)
  end,
  test_takeover_restore_dark = function(T)
    local woke = { a = true }
    T.eq(takeover.restoreDark{ woke = woke, open = { a = true }, viewUp = true, ssActive = true }, false)
    -- the waking event cleared, the view stays: dark again
    T.eq(takeover.restoreDark{ woke = woke, open = {}, viewUp = true, ssActive = true }, true)
    T.eq(takeover.restoreDark{ woke = woke, open = { b = true }, viewUp = true, ssActive = true }, true)
    -- one of two waking events still open
    T.eq(takeover.restoreDark{ woke = { a = true, b = true }, open = { b = true }, viewUp = true, ssActive = true }, false)
    -- view gone (the screensaver darkens itself) or screensaver closed (owner woke it)
    T.eq(takeover.restoreDark{ woke = woke, open = {}, viewUp = false, ssActive = true }, false)
    T.eq(takeover.restoreDark{ woke = woke, open = {}, viewUp = true, ssActive = false }, false)
    -- nothing woke the screen
    T.eq(takeover.restoreDark{ woke = {}, open = {}, viewUp = true, ssActive = true }, false)
    T.eq(takeover.restoreDark{}, false)
  end,

  -- Minor 3: a done alert waits for a screensaver (any mode), never shows
  -- over a screen in use, and goes once nothing else holds the view
  test_takeover_done_waits_for_screensaver = function(T)
    T.eq(takeover.decide{ ssActive=false, mode="whenStopped", ssEventOpen=true }, "none")
    T.eq(takeover.decide{ ssActive=false, mode="whenPlaying", ssEventOpen=true }, "none")
    T.eq(takeover.decide{ ssActive=true, mode="whenStopped", ssEventOpen=true }, "show")
    T.eq(takeover.decide{ ssActive=true, mode="whenOff", ssEventOpen=true }, "show")
    T.eq(takeover.decide{ ssActive=true, mode="whenPlaying", ssEventOpen=true }, "show")
    -- the owner woke the screen (screensaver gone): the view goes, done stays open
    T.eq(takeover.decide{ ssActive=false, mode="whenStopped", ssEventOpen=true, viewShown=true }, "hide")
    -- urgent alerts still cover any screen
    T.eq(takeover.decide{ ssActive=false, mode="whenStopped", ssEventOpen=true, eventOpen=true }, "show")
  end,
}
