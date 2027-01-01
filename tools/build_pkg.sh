#!/bin/bash
# Builds dist/ReaSession-<version>.pkg, a macOS installer (see installer/postinstall for what it does).
#   tools/build_pkg.sh
# The package is not signed unless SIGN="Developer ID Installer: ..." is set.
set -e
REPO="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(sed -n 's/^-- @version *//p' "$REPO/ReaSession.lua")"
BUILD="$REPO/dist/build"
rm -rf "$BUILD"
mkdir -p "$BUILD/scripts/files/reasession" "$BUILD/resources"

cp "$REPO/installer/postinstall" "$BUILD/scripts/"
cp "$REPO"/ReaSession*.lua "$REPO/README.md" "$BUILD/scripts/files/"
cp "$REPO"/reasession/*.lua "$BUILD/scripts/files/reasession/"
for f in "$REPO"/installer/resources/*.html; do
  sed "s/__VERSION__/$VERSION/g" "$f" > "$BUILD/resources/$(basename "$f")"
done
sed "s/__VERSION__/$VERSION/g" "$REPO/installer/distribution.xml" > "$BUILD/distribution.xml"

xattr -cr "$BUILD"
export COPYFILE_DISABLE=1
pkgbuild --nopayload --scripts "$BUILD/scripts" --identifier com.andrixb.reasession --version "$VERSION" \
  "$BUILD/reasession-component.pkg" >/dev/null
OUT="$REPO/dist/ReaSession-$VERSION.pkg"
productbuild --distribution "$BUILD/distribution.xml" --resources "$BUILD/resources" --package-path "$BUILD" \
  ${SIGN:+--sign "$SIGN"} "$OUT" >/dev/null
rm -rf "$BUILD"
echo "$OUT"
