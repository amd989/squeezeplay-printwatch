# squeezeplay-printwatch

PrintWatch turns a Squeezebox Touch into a status screen for your 3D
printers. When the Touch is idle and a printer is running, it shows a
picture of the model, percent done, time left and the finish time, with your
other printers in a strip along the bottom. When a print finishes, fails or
needs you, the Touch shows it and plays a short sound.

It talks to the printers directly over your own network, with no cloud
account and no server in between. It only reads: it can never pause, cancel
or change a print.

<p align="center">
  <img src="docs/images/printing.png" width="480" alt="PrintWatch on the Touch: a boat model at 42%, 1h 11m left, finishing around 19:24, with three other printers in a strip below">
</p>

## Screenshots

| | |
|---|---|
| <img src="docs/images/done.png" width="400" alt="Green Done screen: a yellow USB-C insert, 19m total, with three other printers in a strip below"><br>Print finished | <img src="docs/images/attention.png" width="400" alt="Amber Needs attention screen: filament runout"><br>Printer needs you |
| <img src="docs/images/failed.png" width="400" alt="Red Failed screen: thermal runaway"><br>Print failed | <img src="docs/images/add-printer.png" width="400" alt="Add manually menu listing Moonraker, PrusaLink, OctoPrint and Mariner"><br>Adding a printer by hand |

Captured from a real Touch. The finished print is a real one; the boat is
simulated, to show the other states.

## Supported printers

| Type | Used by |
|---|---|
| Moonraker | Klipper printers (Fluidd, Mainsail) |
| PrusaLink | Prusa printers, with an API key or username and password |
| OctoPrint | anything behind OctoPrint (built from its documentation, not tried against a real server) |
| [Mariner](https://github.com/mariner3d/mariner) | resin printers |

## Requirements

- A Squeezebox Touch. Tested on firmware 9.0.1 only. Other SqueezePlay
  devices (Radio, Controller) are untested, and the screen is laid out for
  the Touch's 480x272 display.
- For the SSH install, a computer with `sh`, `ssh` and `tar`: Linux, macOS, or
  Windows with Git Bash.
- The Touch and the printers on the same network.

## Install from the Touch's screen

This needs Lyrion Music Server 9.2 (a build from 2026-11-29 or later). Older
servers cannot pass the download on to the Touch, so use the SSH install below
with those.

1. In the music server's web settings, open the plugin settings, find
   Additional Repositories, and add:

   ```
   https://amd989.github.io/squeezeplay-printwatch/repo.xml
   ```

   The server may first ask you to accept the risk of third-party plugins.

2. On the Touch, open Settings > Advanced > Applet Installer. Untick
   Recommended Applets Only, choose PrintWatch, then Install. The Touch
   restarts by itself.
3. Open Settings > Printers > Find printers. Tick your printers, choose Add
   selected, and enter an API key or login where it asks for one.

Updates and removal are in the same Applet Installer menu. Your printers and
settings are kept.

## Install over SSH

1. On the Touch, open Settings > Advanced > Remote Login and enable SSH. The
   screen shows the root password and the address to connect to.
2. Set up key login from your computer. The scripts do not ask for a
   password, so this step is required. If you have no key yet, run
   `ssh-keygen` first. Then, with your own key file and address:

   ```
   cat ~/.ssh/id_ed25519.pub | ssh root@<touch-ip> "mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
   ```

3. Download `squeezeplay-printwatch-<version>.tar.gz` from the
   [latest release](https://github.com/amd989/squeezeplay-printwatch/releases/latest),
   unpack it and run the installer. Music stops for a few seconds while
   SqueezePlay restarts.

   ```
   tar xzf squeezeplay-printwatch-<version>.tar.gz
   cd squeezeplay-printwatch-<version>
   sh scripts/deploy.sh --restart root@<touch-ip>
   ```

   Or clone this repository and run the same `deploy.sh` command from it.

4. On the Touch, open Settings > Printers > Find printers. Tick your
   printers, choose Add selected, and enter an API key or login where it
   asks for one. Use Add manually for a printer the scan misses.

To update, download the new release (or run `git pull` in a clone) and run
the same `deploy.sh` command again. Your printers and settings are kept.

To remove it:

```
sh scripts/deploy.sh --uninstall --restart root@<touch-ip>
```

**Do not stop SqueezePlay by hand** with `/etc/init.d/squeezeplay stop`: the
Touch's hardware watchdog reboots the device when it is gone. Use `restart`.

## More

- [PrintWatch manual](applets/PrintWatch/README.md): using the screen,
  settings, alerts, quiet hours, known limits, tests and developer notes.
- [Touch Wi-Fi after reboot](docs/touch-wifi-boot.md): a fix for a Touch
  with a static IP that stays offline after a reboot.
- [squeezeplay-tls](https://github.com/amd989/squeezeplay-tls): HTTPS for
  SqueezePlay applets. PrintWatch does not need it.

## Layout

| Path | What |
|---|---|
| `applets/PrintWatch/` | the applet |
| `applets/PrintWatch/touchkit_*.lua` | general modules: HTTP, Digest login, polling, network scan |
| `scripts/` | install, test and developer scripts |
| `test/` | unit tests and recorded printer replies |
| `device/`, `docs/` | the Wi-Fi boot fix |

## License

MIT, see [LICENSE](LICENSE). Not affiliated with Logitech, Lyrion or any
printer maker.
