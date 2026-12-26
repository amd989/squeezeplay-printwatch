# Touch Wi-Fi after reboot

Squeezebox Touch at 192.0.2.86, firmware 9.0.1 r17084, wpa_supplicant
v0.5.7-MSI-1, Marvell sd8686 over SDIO. Network `HomeWiFi`, static IP set from
the Touch's own screen.

## Symptom

After a reboot or power cut the Touch stayed offline until someone
reconnected it on its screen. jive reported no address ("not finding DHCP").

## Root cause

`/etc/network/interfaces` had:

```
auto wlan0=OldWiFi
iface HomeWiFi inet static
	address 192.0.2.86
	...
```

At boot `/etc/init.d/rcS` runs `wlan start`, then `ifup -a &`. The `auto`
line asks for logical interface `OldWiFi`, which has no `iface` stanza (the
`OldWiFi` network was removed earlier), so `ifup` silently does nothing and
the static address is never set. Dry runs on the device:

```
# ifup -n -v -f wlan0=OldWiFi      -> prints nothing, exit 0
# ifup -n -v -f wlan0=HomeWiFi        -> ifconfig wlan0 192.0.2.86 ..., route add default gw 192.0.2.1
```

Log evidence from the watchdog reboot at 18:49 on 2026-12-15 (device clock
still at 1970 until NTP): wpa_supplicant associated with HomeWiFi 17 s into boot
(`CTRL-EVENT-CONNECTED ... completed (auth)` at 05:53:41), yet squeezeplay
logged `Network is unreachable` and `Cannot get ip_address` for the next
22 minutes, until the owner reconnected from the screen at about 19:10.

Why the `auto` line was stale: jive's static-IP flow
(`Networking:t_setStaticIP`) rewrites only the `iface` stanza and calls
`_ifUp`; only `t_selectNetwork` updates the `auto` line. So setting a static
IP on HomeWiFi left `auto` pointing at the previous network. The screen reconnect
works because `_ifUp` runs `ifup wlan0=HomeWiFi` directly, which is why it always
looked fine until the next boot.

## Second failure mode (not reproduced)

After the 16:41 watchdog reboot the log showed one association attempt
(`Association request to the driver failed`, then `Authentication with
00:00:00:00:00:00 timed out.`) and no retry. Those logs were in RAM and were
lost with the 18:49 reboot, so this one is not proven. Even had it
associated, the stale `auto` line above would still have left it without an
address.

## Changes on the device

1. `/etc/network/interfaces`: `auto wlan0=OldWiFi` changed to `auto wlan0=HomeWiFi`.
   Backup: `/etc/network/interfaces.orig`. This is the line jive itself
   writes when a network is selected on screen.
2. New `/etc/init.d/rcS.local` (copy in `device/wifi-boot/rcS.local`). rcS
   already runs it if it is executable. It runs in the background for up to
   20 minutes after boot:
   - wlan0 not associated and wpa_supplicant idle for 90 s or more: run
     `wpa_cli reassociate`, at most once a minute. This is the step the screen
     reconnect also does.
   - associated but no address: `ifup` the `auto wlan0=...` entry.
   - associated with an address: log `ok` and exit.
   It never disconnects or takes an interface down. Each boot appends a line
   to `/media/mmcblk0p1/wifi-boot.log` on the SD card, plus the
   wpa_supplicant syslog lines when it had to act or gave up, so the next
   failure leaves evidence that survives a reboot.

To undo: `cp /etc/network/interfaces.orig /etc/network/interfaces` and
`rm /etc/init.d/rcS.local`.

## If the network is changed on screen again

Selecting a network on the Touch's screen rewrites the `auto` line correctly.
Setting a static IP for a network does not: after doing that, check that
`grep ^auto /etc/network/interfaces` names the same network as the `iface`
stanza.

## Verification

- Before the power cycle: the keeper ran live while connected and logged
  `ok: state=COMPLETED ip=192.0.2.86 after 30s, acted=0`.
- Owner-attended power cycle, 2026-12-15 about 19:47 (`Reset status: Power
  On`): no one touched the screen. wpa_supplicant joined HomeWiFi 29 s after
  `Starting wlan`, `ifstate` shows `wlan0=HomeWiFi`, wlan0 has 192.0.2.86 with
  the default route via 192.0.2.1, and SSH answered within about a minute.
  Zero `Network is unreachable` lines this boot (the 18:49 boot had 22
  minutes of them). The keeper logged
  `ok: state=COMPLETED ip=192.0.2.86 after 30s, acted=0`, so the config
  fix alone restored the network; the keeper did not need to act. The
  `CMD_RESP: cmd 0x801f error` driver line still appears at every boot and
  is harmless here.
