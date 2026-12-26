#!/bin/sh
# Dev only: write the printers from scripts/printers.local into the PrintWatch settings on the Touch,
# with debug logging on (/tmp/printwatch.log). Replaces any existing PrintWatch
# settings, including stored events.
# Usage: [PRUSA_USER=... PRUSA_PASS=...] [FAKE=1] sh scripts/seed.sh root@<touch-ip>
# The address can also come from the TOUCH_HOST environment variable. See
# scripts/printers.example for the format of printers.local.
# The PrusaLink credentials are only written when both variables are set.
# FAKE=1 adds the fake Moonraker printer (test/fake_printer.lua) on
# 127.0.0.1:7199 as "fake".
# Git Bash must not rewrite "/..." arguments for the native ssh.exe.
export MSYS_NO_PATHCONV=1
HOST="${1:-$TOUCH_HOST}"
[ -n "$HOST" ] || { echo "which Touch? add root@<touch-ip>, or set TOUCH_HOST" >&2; exit 2; }
PRINTERS="$(dirname "$0")/printers.local"
SSH="ssh -o BatchMode=yes $HOST"
DIR=/etc/squeezeplay/userpath/settings
FILE="$DIR/PrintWatch.lua"

# jive keeps each applet's settings in $DIR/<Applet>.lua as "settings = {...}"
echo "settings files in $DIR:"
$SSH "ls $DIR" || { echo "cannot list $DIR on $HOST" >&2; exit 1; }

# Lua string literal
luastr() {
  printf '"%s"' "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')"
}

PRUSA_CREDS=""
if [ -n "$PRUSA_USER" ] && [ -n "$PRUSA_PASS" ]; then
  PRUSA_CREDS=",user=$(luastr "$PRUSA_USER"),pass=$(luastr "$PRUSA_PASS")"
  echo "PrusaLink credentials: from PRUSA_USER/PRUSA_PASS"
else
  echo "PrusaLink credentials: none (PRUSA_USER/PRUSA_PASS not set)"
fi

# One line: jive's settings loader joins the file's lines without newlines.
P=""
if [ -f "$PRINTERS" ]; then
  while read -r type host port name; do
    case "$type" in ""|"#"*) continue ;; esac
    creds=""; [ "$type" = prusalink ] && creds="$PRUSA_CREDS"
    P="$P{id=\"$type:$host:$port\",type=\"$type\",host=\"$host\",port=$port,name=$(luastr "$name")$creds},"
  done < "$PRINTERS"
elif [ "$FAKE" != 1 ]; then
  echo "$PRINTERS missing: copy scripts/printers.example to it and edit it" >&2
  exit 1
fi
if [ "$FAKE" = 1 ]; then
  P="$P"'{id="moonraker:127.0.0.1:7199",type="moonraker",host="127.0.0.1",port=7199,name="fake"},'
  echo "fake printer: moonraker on 127.0.0.1:7199"
fi
LINE="settings = {printers={$P},events={},debug=true,}"

printf '%s\n' "$LINE" | $SSH "cat > /tmp/PrintWatch.lua.new" || exit 1

# Stop SqueezePlay first so it cannot write its in-memory settings over ours.
# The hardware watchdog (/etc/watchdog.conf) checks the pid in
# /var/run/squeezeplay.pid every 5 s and reboots the Touch when it is gone, so
# never use a plain stop with a wait: stopwdog leaves a placeholder "sleep 1h"
# pid there. restart then kills the placeholder and starts jive right away
# (start alone refuses while the placeholder is alive).
# If stopwdog fails, the settings file is not touched; SqueezePlay is
# restarted anyway (stopwdog may have stopped it half way) and the script
# exits 3. A failed mv still restarts SqueezePlay, then exits 4. A failed
# restart exits 5.
$SSH "
  cd /
  pid=\$(cat /var/run/squeezeplay.pid 2>/dev/null)
  if ! /etc/init.d/squeezeplay stopwdog >/dev/null 2>&1; then
    /etc/init.d/squeezeplay restart >/dev/null 2>&1
    exit 3
  fi
  n=0
  while [ -n \"\$pid\" ] && kill -0 \$pid 2>/dev/null && [ \$n -lt 20 ]; do sleep 1; n=\$((n+1)); done
  mvrc=0
  mv /tmp/PrintWatch.lua.new $FILE && chmod 600 $FILE || mvrc=1
  /etc/init.d/squeezeplay restart >/dev/null 2>&1 || exit 5
  [ \$mvrc -eq 0 ] || exit 4
"
rc=$?
case $rc in
  0) echo "wrote $FILE and restarted SqueezePlay" ;;
  3) echo "stopwdog failed on $HOST: settings not written, SqueezePlay restarted" >&2; exit 1 ;;
  4) echo "mv to $FILE failed on $HOST: settings not written, SqueezePlay restarted" >&2; exit 1 ;;
  5) echo "restart failed on $HOST: check SqueezePlay now (the watchdog reboots without it)" >&2; exit 1 ;;
  *) echo "seeding failed on $HOST (rc=$rc)" >&2; exit 1 ;;
esac
