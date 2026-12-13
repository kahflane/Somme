#!/usr/bin/env bash
# Packs Somme.app into the Mac installer: a disk image that opens on a window
# with the app on the left and a shortcut to Applications on the right, so
# installing is one drag.
#
# Usage:
#   scripts/make-dmg.sh <path to Somme.app> <dmg to write>
#
# Settings (environment):
#   SOMME_DMG_LAYOUT=0   leave the window as Finder shows it by default. The
#                        layout is set by asking Finder, which can show a
#                        permission prompt on your own Mac.
#
# Only tools that come with macOS are used: hdiutil, ditto, osascript.
# Signing and notarizing the image is the release workflow's job.
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: $0 <Somme.app> <out.dmg>" >&2
  exit 2
fi
APP="$1"
DMG="$2"
NAME="Somme"

if [[ ! -d "$APP/Contents/MacOS" ]]; then
  echo "error: no app at $APP" >&2
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/somme-dmg.XXXXXX")"
MOUNT=""
cleanup() {
  if [[ -n "$MOUNT" && -d "$MOUNT" ]]; then hdiutil detach "$MOUNT" -quiet -force || true; fi
  rm -rf "$WORK"
}
trap cleanup EXIT

STAGE="$WORK/stage"
mkdir -p "$STAGE"
# ditto keeps the signature, the notarization ticket and the links.
ditto "$APP" "$STAGE/$NAME.app"
ln -s /Applications "$STAGE/Applications"

# hdiutil now and then says "Resource busy" (exit 16) while the system is
# still looking at a new file, most often on build servers. Waiting and
# trying again is the known fix.
retry() {
  local try=1
  until "$@"; do
    if (( try >= 5 )); then return 1; fi
    echo "    $1 did not work (try $try of 5), again in $(( try * 5 ))s" >&2
    sleep $(( try * 5 ))
    try=$(( try + 1 ))
  done
}
make_rw() {
  rm -f "$WORK/rw.dmg"
  hdiutil create -srcfolder "$STAGE" -volname "$NAME" -fs HFS+ \
    -format UDRW -size "${size_mb}m" "$WORK/rw.dmg" >/dev/null
}
compress() {
  rm -f "$DMG"
  hdiutil convert "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG" >/dev/null
}

# A writable image first, so the window can be arranged.
size_mb=$(( $(du -sm "$STAGE" | cut -f1) + 40 ))
retry make_rw
MOUNT="$WORK/mnt"
mkdir -p "$MOUNT"
retry hdiutil attach -quiet -readwrite -noverify -noautoopen -mountpoint "$MOUNT" "$WORK/rw.dmg"

if [[ "${SOMME_DMG_LAYOUT:-1}" != "0" ]]; then
  # The app on the left, Applications on the right, big icons, no toolbar.
  # Finder writes this into the image's .DS_Store. If Finder does not answer
  # (no screen, no permission), the image still works with the plain layout.
  layout=$(cat <<EOF
tell application "Finder"
  set f to POSIX file "$MOUNT" as alias
  open f
  set w to container window of f
  set current view of w to icon view
  set toolbar visible of w to false
  set statusbar visible of w to false
  set the bounds of w to {200, 120, 860, 520}
  set o to the icon view options of w
  set arrangement of o to not arranged
  set icon size of o to 128
  set text size of o to 13
  set position of item "$NAME.app" of w to {180, 180}
  set position of item "Applications" of w to {480, 180}
  update f without registering applications
  delay 1
  close w
end tell
EOF
)
  if osascript -e "$layout" >/dev/null 2>&1; then
    echo "The window is arranged."
  else
    echo "note: Finder did not arrange the window; the image has the plain layout."
  fi
fi
rm -rf "$MOUNT/.fseventsd" "$MOUNT/.Trashes"
sync
retry hdiutil detach "$MOUNT" || hdiutil detach "$MOUNT" -force
MOUNT=""

mkdir -p "$(dirname "$DMG")"
retry compress
hdiutil verify -quiet "$DMG"
ls -lh "$DMG"
