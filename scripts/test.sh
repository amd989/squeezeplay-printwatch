#!/bin/sh
# Run the Lua unit tests on the Squeezebox Touch using its own Lua 5.1.
# Usage: sh scripts/test.sh root@<touch-ip>   (or set TOUCH_HOST)
HOST="${1:-$TOUCH_HOST}"
[ -n "$HOST" ] || { echo "which Touch? add root@<touch-ip>, or set TOUCH_HOST" >&2; exit 2; }
SSH="ssh -o BatchMode=yes $HOST"
cd "$(dirname "$0")/.." || exit 1

if ! $SSH 'test -x /tmp/lua'; then
  if [ ! -f tls/out/test/lua ]; then
    echo "tls/out/test/lua missing: clone https://github.com/amd989/squeezeplay-tls as tls and run tls/build.sh" >&2
    exit 1
  fi
  cat tls/out/test/lua | $SSH 'cat > /tmp/lua; chmod +x /tmp/lua' || exit 1
fi

DIRS=""; for d in touchkit applets test; do [ -d "$d" ] && DIRS="$DIRS $d"; done
tar cf - $DIRS | $SSH 'rm -rf /tmp/pwtest && mkdir -p /tmp/pwtest && cd /tmp/pwtest && tar xf -' || exit 1

$SSH 'cd /tmp/pwtest && LUA_PATH="" /tmp/lua -e "package.path=\"/tmp/pwtest/?.lua;/usr/share/jive/?.lua;/usr/share/lua/5.1/?.lua;\"..package.path" test/run.lua'
