#!/bin/sh
# Build the release package from a commit or tag (committed files only).
# Usage: sh scripts/package.sh <version> [commit]   e.g. 0.1.0 v0.1.0
# Writes dist/squeezeplay-printwatch-<version>.tar.gz and its .sha256.
[ -n "$1" ] || { echo "usage: sh scripts/package.sh <version> [commit]" >&2; exit 2; }
cd "$(dirname "$0")/.." || exit 1
NAME="squeezeplay-printwatch-$1"
mkdir -p dist || exit 1
git archive --format=tar.gz --prefix="$NAME/" -o "dist/$NAME.tar.gz" "${2:-HEAD}" \
  README.md LICENSE applets touchkit scripts/deploy.sh device docs || exit 1
cd dist && sha256sum "$NAME.tar.gz" > "$NAME.tar.gz.sha256" && cat "$NAME.tar.gz.sha256"
