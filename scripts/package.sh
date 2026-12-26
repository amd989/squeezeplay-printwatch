#!/bin/sh
# Build the release files from a commit or tag (committed files only).
# Usage: sh scripts/package.sh <version> [commit]   e.g. 0.2.0 v0.2.0
# Writes to dist/:
#   squeezeplay-printwatch-<version>.tar.gz (.sha256)  for scripts/deploy.sh
#   site/PrintWatch-<version>.zip, site/repo.xml       for the Applet Installer
# site/ goes on the gh-pages branch. The Touch cannot do https and GitHub Pages
# only serves https, so this needs a music server that downloads the zip for
# the Touch: Lyrion Music Server 9.2 (builds from 2026-11-29). The server finds
# the zip by its SHA-1, so <sha> is required.
[ -n "$1" ] || { echo "usage: sh scripts/package.sh <version> [commit]" >&2; exit 2; }
cd "$(dirname "$0")/.." || exit 1
VER="$1"; REF="${2:-HEAD}"
SITE=amd989.github.io/squeezeplay-printwatch
NAME="squeezeplay-printwatch-$VER"
mkdir -p dist/site || exit 1
git archive --format=tar.gz --prefix="$NAME/" -o "dist/$NAME.tar.gz" "$REF" \
  README.md LICENSE applets scripts/deploy.sh device docs || exit 1
(cd dist && sha256sum "$NAME.tar.gz" > "$NAME.tar.gz.sha256") || exit 1

# The installer unpacks the zip straight into applets/PrintWatch, so the files
# sit at its root. It crashes on zips with folders ("attempt to call method
# 'close'"), leaving a half-installed applet, so the applet must stay flat.
if git ls-tree "$REF:applets/PrintWatch" | grep -q " tree "; then
  echo "applets/PrintWatch must not have subfolders (Applet Installer bug)" >&2
  exit 1
fi
ZIP="PrintWatch-$VER.zip"
git archive --format=zip --mtime="$(git log -1 --format=%cI "$REF")" \
  -o "dist/site/$ZIP" "$REF:applets/PrintWatch" || exit 1
SHA=$(sha1sum "dist/site/$ZIP" | cut -d" " -f1)
cat > dist/site/repo.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<extensions>
  <details>
    <title lang="EN">PrintWatch</title>
  </details>
  <applets>
    <applet name="PrintWatch" version="$VER" target="fab4" minTarget="9.0" maxTarget="*">
      <title lang="EN">PrintWatch</title>
      <desc lang="EN">3D printer status screen: shows running prints on an idle Touch and alerts when one finishes, fails or needs you. Supports Moonraker (Klipper), PrusaLink, OctoPrint and Mariner.</desc>
      <creator>Alejandro Mora</creator>
      <link>https://github.com/amd989/squeezeplay-printwatch</link>
      <url>https://$SITE/$ZIP</url>
      <sha>$SHA</sha>
    </applet>
  </applets>
</extensions>
XML
echo "$SHA  $ZIP"
cat "dist/$NAME.tar.gz.sha256"
