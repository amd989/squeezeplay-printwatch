#!/bin/sh
# Install (or remove) the PrintWatch applet and the touchkit modules on the Touch.
# Usage: sh scripts/deploy.sh [--restart] [--uninstall] root@<touch-ip>
# The address can also come from the TOUCH_HOST environment variable.
#   applets/PrintWatch -> /usr/share/jive/applets/PrintWatch
#   touchkit           -> /usr/share/lua/5.1/touchkit
# --restart restarts SqueezePlay afterwards (interrupts music for a few seconds).
# It uses the init script's restart (stop then start at once): the hardware
# watchdog reboots the Touch if the SqueezePlay pid is gone for long, so never
# stop it and wait.
# --uninstall removes both folders; the applet settings file is kept.
# Git Bash rewrites arguments that start with "/" into Windows paths before
# they reach the native ssh.exe ("/etc/init.d/..." became "C:/Program
# Files/Git/etc/init.d/..." and the restart silently failed); turn that off.
export MSYS_NO_PATHCONV=1
HOST="$TOUCH_HOST"
RESTART=0
UNINSTALL=0
for a in "$@"; do
  case "$a" in
    --restart) RESTART=1 ;;
    --uninstall) UNINSTALL=1 ;;
    -*) echo "unknown option: $a" >&2; exit 2 ;;
    *) HOST="$a" ;;
  esac
done
[ -n "$HOST" ] || { echo "which Touch? add root@<touch-ip>, or set TOUCH_HOST" >&2; exit 2; }
SSH="ssh -o BatchMode=yes $HOST"
cd "$(dirname "$0")/.." || exit 1

APPLET_DIR=/usr/share/jive/applets/PrintWatch
LUA_DIR=/usr/share/lua/5.1/touchkit

if [ "$UNINSTALL" = 1 ]; then
  $SSH "rm -rf $APPLET_DIR $LUA_DIR" || exit 1
  echo "removed $APPLET_DIR and $LUA_DIR from $HOST"
else
  tar cf - -C applets PrintWatch \
    | $SSH "rm -rf $APPLET_DIR && cd /usr/share/jive/applets && tar xf -" || exit 1
  tar cf - touchkit \
    | $SSH "rm -rf $LUA_DIR && cd /usr/share/lua/5.1 && tar xf -" || exit 1
  echo "installed PrintWatch and touchkit on $HOST"
fi

if [ "$RESTART" = 1 ]; then
  # redirect on the device: jive must not keep the ssh channel open
  $SSH "cd / && /etc/init.d/squeezeplay restart >/dev/null 2>&1"
  rc=$?
  [ $rc -eq 0 ] || { echo "restart failed on $HOST (rc=$rc)" >&2; exit 1; }
  echo "restarted SqueezePlay"
fi
