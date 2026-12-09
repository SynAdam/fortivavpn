#!/usr/bin/env bash
#
# Makes the Mac disk image of an app, laid out so people see how to install
# it: the app on the left, the Applications folder on the right, and a
# background that says to drag one to the other (macos/dmg_background.py).
#
#   macos/disk_image.sh APP OUT.dmg
#
# macos/build.sh runs it, then signs and notarizes OUT. It runs alone too,
# to look at the window without a release build; DMG_VOLUME then names the
# volume something else, to try it while a "Fortiva VPN" disk is open.
#
# Finder keeps a window's layout in the folder's .DS_Store, and only Finder
# writes one, so the layout is set by asking Finder (AppleScript) on a
# writable copy of the image, which is then compressed. The first run asks
# to let the terminal control Finder (System Settings, Privacy & Security,
# Automation).
#
set -euo pipefail

die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

[[ $# -eq 2 ]] || die "usage: macos/disk_image.sh APP OUT.dmg"
app=${1%/}
out=$2
[[ -d "$app" && "$app" == *.app ]] || die "not an app: $app"
[[ "$out" == *.dmg ]] || die "not a .dmg name: $out"

here="$(cd "$(dirname "$0")" && pwd)"
readonly VOLUME="${DMG_VOLUME:-Fortiva VPN}"
# The window's content in points, the icons' centres and size: the same as
# macos/dmg_background.py, which drew the background for them.
readonly WIDTH=660 HEIGHT=380
readonly APP_X=170 APPLICATIONS_X=490 ICONS_Y=196 ICON=128 TEXT=13

name=$(basename "$app")
for picture in background.png background@2x.png; do
  [[ -f "$here/dmg/$picture" ]] || die "no macos/dmg/$picture (python3 macos/dmg_background.py)"
done

work=$(mktemp -d)
mount=""
cleanup() {
  if [[ -n "$mount" ]]; then hdiutil detach -quiet -force "$mount" 2>/dev/null || true; fi
  rm -rf "$work"
}
trap cleanup EXIT

stage="$work/stage"
mkdir -p "$stage/.background"
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
# One picture with both sizes, so Retina screens get the sharp one.
tiffutil -cathidpicheck "$here/dmg/background.png" "$here/dmg/background@2x.png" \
  -out "$stage/.background/background.tiff" 2>/dev/null

writable="$work/writable.dmg"
hdiutil create -quiet -volname "$VOLUME" -srcfolder "$stage" -fs HFS+ -format UDRW \
  -size "$(( $(du -sm "$stage" | cut -f1) + 20 ))m" "$writable"
# Where a person's Mac will mount it, /Volumes/<name>, since Finder keeps
# the background's place by its path. Another disk of that name would take
# it.
[[ ! -e "/Volumes/$VOLUME" ]] || die "a disk named $VOLUME is open; eject it first"
hdiutil attach -quiet -readwrite -noverify -noautoopen "$writable"
mount="/Volumes/$VOLUME"
[[ -d "$mount/$name" ]] || die "the image did not mount at $mount"

# Finder's window bounds hold its title bar, which the background does not.
title_bar=28
osascript - "$VOLUME" "$name" <<EOF || die "Finder did not lay out the window. Allow the terminal to control Finder in System Settings, Privacy & Security, Automation, and run it again."
on run argv
  set appName to item 2 of argv
  tell application "Finder"
    tell disk (item 1 of argv)
      open
      set current view of container window to icon view
      set toolbar visible of container window to false
      set statusbar visible of container window to false
      set bounds of container window to {200, 120, 200 + $WIDTH, 120 + $HEIGHT + $title_bar}
      set opts to icon view options of container window
      set arrangement of opts to not arranged
      set icon size of opts to $ICON
      set text size of opts to $TEXT
      set label position of opts to bottom
      set shows item info of opts to false
      set shows icon preview of opts to false
      set background picture of opts to file ".background:background.tiff"
      set position of item appName to {$APP_X, $ICONS_Y}
      set position of item "Applications" to {$APPLICATIONS_X, $ICONS_Y}
      close
      open
      update without registering applications
      delay 1
      close
    end tell
  end tell
end run
EOF

# Wait for Finder to write the layout, then leave out what the mount added.
for _ in $(seq 1 20); do
  [[ -f "$mount/.DS_Store" ]] && break
  sleep 0.5
done
[[ -f "$mount/.DS_Store" ]] || die "Finder wrote no layout"
rm -rf "$mount/.fseventsd" "$mount/.Trashes"
sync
hdiutil detach -quiet "$mount" || hdiutil detach -quiet -force "$mount"
mount=""

rm -f "$out"
hdiutil convert -quiet "$writable" -format UDZO -imagekey zlib-level=9 -o "$out"
