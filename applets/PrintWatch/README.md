# PrintWatch

PrintWatch is a SqueezePlay applet for the Squeezebox Touch that shows your
3D printers. When the Touch is idle and a printer is printing, the printer
screen replaces the clock: a picture of the model, percent done, time left
and the finish time, with every other printer in a strip along the bottom.
When a print finishes, fails or needs you, the Touch shows it and plays a
short sound.

PrintWatch only reads from the printers. It sends GET requests and nothing
else, so it can never pause, cancel or change a print.

## Install

See the [main README](../../README.md#install) for the full steps. In short,
with SSH key login to the Touch:

```
sh scripts/deploy.sh --restart root@<touch-ip>
```

This copies `applets/PrintWatch` and `touchkit` to the Touch and restarts
SqueezePlay. Music stops for a few seconds during the restart. Without
`--restart` the files are copied but the running SqueezePlay keeps the old
code until its next start. Set `TOUCH_HOST=root@<touch-ip>` to leave the
address out of the commands.

After installing, go to Settings > Printers > Find printers to add your
printers (see Settings below).

## Uninstall

```
sh scripts/deploy.sh --uninstall --restart root@<touch-ip>
```

This removes the applet and the `touchkit` modules and restarts
SqueezePlay. The settings file is kept. Delete it by hand if you want it
gone, for example because it holds the PrusaLink password:
`ssh root@<touch-ip> rm /etc/squeezeplay/userpath/settings/PrintWatch.lua`
(do this after the restart, or SqueezePlay writes it again).

## Where things live on the Touch

| What | Where |
|---|---|
| The applet | `/usr/share/jive/applets/PrintWatch/` |
| Shared modules | `/usr/share/lua/5.1/touchkit/` |
| Settings (printers, credentials, events) | `/etc/squeezeplay/userpath/settings/PrintWatch.lua` |
| Debug log | `/tmp/printwatch.log` (rotates to `printwatch.log.1` at 512 KB) |

The root filesystem of the Touch is a read-only image with a writable
overlay (unionfs) on its internal flash, mounted at `/mnt/storage`. The
applet, the modules and the settings file are written to that overlay, so
they survive reboots and power cuts. Nothing goes on the SD card. The debug
log is in `/tmp`, which is in RAM and is cleared at every boot.

## Using it

- **Home > Printers** opens the printer screen at any time.
- **On its own:** when the Touch would start its screensaver in the
  "stopped" or "off" (standby) mode and a printer is printing or paused,
  the printer screen comes up instead of the clock. While music plays,
  Now Playing stays as before. When nothing is printing, your normal
  screensaver runs exactly as before.
- **Several prints at once:** the big area at the top switches between the
  printing printers every 10 seconds.
- **Taps:** tap a printer in the strip to put it at the top for 30
  seconds. Tap anywhere else to close the screen, as with any screensaver.
  With more than four other printers the strip shows three and a `+N`
  chip; tap it for the next page.
- **Touch offline:** when the Touch itself has no network, the strip shows
  one "Touch offline" line instead of an alert for every printer. Lost
  contact is only counted while the Touch is online.

## Settings

Settings > Printers:

- **Find printers** scans the Touch's own network (the /24 around its
  address, about 35 seconds) for Moonraker, PrusaLink, OctoPrint and
  Mariner. A progress line counts the addresses checked. Cancel stops the
  scan; Scan again repeats it. Tick the printers you want, then
  **Add selected**. For each one you are asked:
  - PrusaLink: the API key, if the printer's PrusaLink settings show one.
    Leave it empty to be asked for the username and the password instead
    (leave the username empty too to add it without credentials);
  - OctoPrint: the API key (may be empty if your OctoPrint needs none);
  - every printer: a name (the scan's hostname is filled in).

  Printers you already added show with a check mark and their name.
- **Add manually** is for a printer the scan misses: pick the type, then
  enter the IP address and the port (the usual port is filled in).
- **Each printer** has its own menu:
  - **Rename**;
  - **Credentials** (PrusaLink and OctoPrint only). The username and the
    API key are filled in with what is stored; an empty username or key
    clears it. For PrusaLink, entering an API key replaces a stored
    username and password. The password prompt starts empty and never
    shows the stored password: leave it empty to keep the stored one, or type a new one;
  - **Clear credentials** (PrusaLink and OctoPrint only) removes the
    username, password and API key at once;
  - **Move up** and **Move down** (the order of the list is the order of
    the strip);
  - **Remove** (asks first).
- **Debug log** turns the log in `/tmp/printwatch.log` on or off. It also
  turns the developer commands below on or off. It is near the bottom of
  the menu; scroll down.

Passwords and API keys are stored only in the settings file on the Touch.

## Alerts and sounds

Only changes raise alerts. A printer that is already in error when the
Touch starts, or when you add it, shows red in the strip and stays silent.

| Event | When | Screen | Sound | Goes away |
|---|---|---|---|---|
| Done | printing, then complete | green "Done" with the total print time | chime, once | on a tap, or when that printer starts its next print (also a reprint of the same file) |
| Failed | printing, then error | red "Failed" with the reason | urgent tone, once | on a tap |
| Lost contact | a printing printer does not answer for 60 seconds | red "Lost contact", "no reply since" | urgent tone, once | on a tap, or when the printer answers again (if it comes back in error, Lost contact stays until a tap, next to the Failed alert) |
| Needs attention | paused waiting for you (filament runout, colour change, PrusaLink ATTENTION) | amber "Needs attention" with the reason | attention tone, once | on a tap |
| Paused | paused by you | amber in the top area or the strip | none | when printing resumes |
| Cancelled | cancelled, or idle again before the end | grey "Cancelled" | none | on a tap, after 10 minutes, or when that printer starts its next print |

- Failed, Lost contact and Needs attention cover whatever is on the
  screen, menus and Now Playing included, and keep it lit until a tap.
- Done does not cover a screen you are using: it waits until the
  screensaver starts (in any mode, Now Playing included), then shows over
  it like a screensaver, so it never keeps the screen lit or holds off
  your screensaver. The chime still plays when the print finishes
  (outside quiet hours). Cancelled only shows on an idle screen.
- Several open events stack, the most serious first (failed, lost contact,
  needs attention, done, cancelled). Each tap dismisses one.
- An alert lights the screen, also in standby. Once the alerts that lit it
  are gone, a standby screen goes dark again.
- Events survive restarts. A print that finished while the Touch was off or
  rebooting shows "Done" once when it is back. On Mariner and OctoPrint
  that catch-up may show "Cancelled" instead of "Done" if the last reading
  before the Touch went off was below 99 % (they report idle after a print,
  so the last progress seen decides). A dismissed event does not come back;
  printing the same file again starts fresh, so its finish raises Done
  again.
- A printer switched off mid-print raises Lost contact after 60 seconds.
  Once you dismiss it, that printer no longer takes over the idle screen or
  the top area, and it is checked every 30 seconds instead of every 5
  until it answers again.
- Klipper restarted mid-print (Moonraker): the printer goes from printing
  straight to standby. PrintWatch then reads the last job in Moonraker's
  history: completed shows Done, cancelled shows Cancelled, and an error,
  shutdown or interrupted job shows Failed with "Klipper restarted".
- The three sounds are short WAV files in `sounds/`. They have their own
  sound names, so they play even when the menu click sounds are off. They
  use the Touch's sound effects volume and mix over music.

## Quiet hours

From 22:00 to 08:00 (the Touch's local time) no sound plays at all. The
screens still change. At night a Done screen does not light a dark screen;
Failed, Lost contact and Needs attention still do.

Right after a boot the Touch's clock reads 1970 until it gets the time from
the network. Until then PrintWatch treats it as quiet hours, so a print that
finished while the Touch was off never chimes at night. Events raised in
that moment get the real time as soon as the clock is set.

There is no menu entry for the hours. The settings file can hold
`quietStart` and `quietEnd` (whole hours, for example `quietStart=23,` and
`quietEnd=7,`). SqueezePlay rewrites that file while it runs, so change it
the way `scripts/seed.sh` does: `stopwdog`, edit, then `restart` (see the
watchdog warning below).

## Supported printers

| Backend | Used by | Notes |
|---|---|---|
| Moonraker | Klipper (Fluidd, Mainsail), port 7125 | thumbnails from the slicer metadata; time left from the slicer estimate |
| PrusaLink | Prusa printers running PrusaLink, port 80 | API key (X-Api-Key header), or HTTP Digest login with the PrusaLink username and password |
| OctoPrint | port 80 or 5000 | API key; thumbnails need the Slicer Thumbnails plugin; built from OctoPrint's documentation, not tried against a real server |
| Mariner | resin printers, port 5000 | progress only; time left is estimated from the progress rate and shown with "~" (after 5 minutes and 1 % of progress seen by the Touch; it starts again after a pause or a restart of SqueezePlay) |

## Known limits

- **Mariner shows no thumbnail.** Its `.ctb` previews are in a format the
  applet does not decode; a resin icon is drawn instead.
- **Prusa Connect is not supported**, only PrusaLink on the printer itself.
- **The password prompt is not masked.** The PrusaLink password is visible
  while you type it (the stored password is never shown).
- **A printer with two network addresses can appear twice in a scan** (for
  example a Pi on both Wi-Fi and Ethernet). It is the same printer; add
  only one of them, or it shows twice in the strip and alerts twice.
- No printer control of any kind, by design.

## Tests

```
sh scripts/test.sh root@<touch-ip>
```

The tests run on the Touch itself with a plain Lua 5.1 built for it
(`tls/out/test/lua`, copied to `/tmp/lua` on first use). To make it, clone
[squeezeplay-tls](https://github.com/amd989/squeezeplay-tls) into `tls/` and
run `sh tls/build.sh` (needs Docker). They cover the backends against recorded printer replies in
`test/fixtures/`, the event rules, polling, the scan, HTTP and Digest, and
the pure parts of the view and setup. The last line reads
`N passed, 0 failed`. The tests do not touch SqueezePlay.

## Watchdog warning

The Touch has a hardware watchdog (`/etc/watchdog.conf`) that checks the
SqueezePlay process id every 5 seconds. If SqueezePlay is gone, the Touch
reboots by itself.

- **Never** run `/etc/init.d/squeezeplay stop` and then wait or work.
- To restart SqueezePlay: `/etc/init.d/squeezeplay restart` (or
  `sh scripts/deploy.sh --restart`).
- To keep it stopped for a moment (for example to edit the settings file):
  `/etc/init.d/squeezeplay stopwdog`, which leaves a placeholder process for
  the watchdog, then `/etc/init.d/squeezeplay restart` when done.
  `scripts/seed.sh` shows the full sequence.

## For developers

- `scripts/seed.sh` replaces the PrintWatch settings with the printers in
  `scripts/printers.local` (copy `scripts/printers.example`) and turns the
  debug log on. It wipes stored events. `FAKE=1`
  adds a fake Moonraker printer on `127.0.0.1:7199` (`test/fake_printer.lua`;
  see its header for how to drive it).
- With **Debug log** on, these files in `/tmp` are read once a second and
  deleted when seen:
  - `printwatch.open` and `printwatch.close` open and close the printer
    screen;
  - `printwatch.shot` saves the top window to `/tmp/printwatch.bmp`;
  - `printwatch.tap` holding `x y` taps the printer screen at that point;
  - `printwatch.cmd` holds one command: `state`, `ss ...`, `power on|off`,
    `quiet <start> <end>`, `tap chip <n>|elsewhere`, `offline <seconds>|clear`
    (the applet treats the Touch as offline for that long; the real network
    is not touched) and the `set ...` commands that drive Settings >
    Printers. The full list is in the comment above `_debugCommand` in
    `PrintWatchApplet.lua`. The log never records the text of
    `set input` (it may be a password or an API key).
- Turn Debug log off when you are done: the log and the commands stop.
