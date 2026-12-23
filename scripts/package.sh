#!/usr/bin/env bash
# No publishing or notarization. Default rehearsal runs without a signing account.
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:---local}"
case "$mode" in
  --local) label=LOCAL-ONLY ;;
  --community) label=COMMUNITY ;;
  --candidate)
    label=UNNOTARIZED
    identity="${AFS_DEVELOPER_ID:-}"
    if [[ "$identity" != "Developer ID Application: "* ]] ||
       ! security find-identity -v -p codesigning | grep -F "\"$identity\"" >/dev/null; then
      echo "Developer ID Application identity required. No development or ad-hoc fallback." >&2
      exit 1
    fi ;;
  *) echo "Use --local, --community or --candidate" >&2; exit 2 ;;
esac
mkdir -p dist
out="$(mktemp -d "$PWD/dist/$label.XXXXXX")"
work="$(mktemp -d)"
mount="$work/mount"
cleanup() {
  if [[ -d "$mount/Auto Frame Studio.app" ]]; then hdiutil detach "$mount" -quiet || return; fi
  python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1])' "$work"
}
trap cleanup EXIT
python3 scripts/release-guard.py --snapshot "$out/source"
mkdir "$work/src"
COPYFILE_DISABLE=1 cp -R "$out/source/." "$work/src/"
(
  cd "$work/src"
  swift test
  AFS_PACKAGE_MODE=distribution AFS_SIGN_IDENTITY=- ./scripts/build-app.sh
)
name="Auto Frame Studio"
root="$work/image"
mkdir "$root"
app="$root/$name.app"
ditto --noextattr --norsrc --noacl "$work/src/build/$name.app" "$app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
exe="$app/Contents/MacOS/AutoFrameStudio"
[[ "$(lipo -archs "$exe")" == arm64 ]]
python3 - "$app" <<'PY'
import pathlib, sys, runpy
scan = runpy.run_path('scripts/release-guard.py')['patterns']
root = pathlib.Path(sys.argv[1])
expected = {'Contents/Info.plist','Contents/Resources/AppIcon.icns',
            'Contents/MacOS/AutoFrameStudio','Contents/_CodeSignature/CodeResources'}
found = set()
for p in root.rglob('*'):
    if p.is_symlink(): sys.exit('Unexpected app link')
    if p.is_dir(): continue
    found.add(str(p.relative_to(root)))
    if p.suffix != '.icns':
        data = p.read_bytes()
        if b'/var/folders/' in data or b'/private/tmp/' in data:
            sys.exit('Blocked app content: temporary build path')
        for label, rule in scan:
            if rule.search(data): sys.exit('Blocked app content: ' + label)
if found != expected: sys.exit('Unexpected app contents')
PY
sign=(-s - --timestamp=none)
if [[ "$mode" == --candidate ]]; then sign=(-s "$identity" --timestamp); fi
# Hardened Runtime requires both grants before macOS can ask for consent.
permissions="$work/Capture.plist"
plutil -create xml1 "$permissions"
for device in camera audio-input; do
  /usr/libexec/PlistBuddy -c "Add :com.apple.security.device.$device bool true" "$permissions"
done
codesign --force --options runtime --entitlements "$permissions" "${sign[@]}" "$app"
codesign --verify --deep --strict "$app"
ln -s /Applications "$root/Applications"
dmg="$out/Auto-Frame-Studio-$version-arm64-$label.dmg"
if [[ "$mode" == --community ]]; then
  dmg="$out/Auto-Frame-Studio-$version-arm64.dmg"
fi
cp "$out/source/LICENSE" "$root/LICENSE.txt"
hdiutil create -quiet -volname "$name" -srcfolder "$root" -fs HFS+ -format UDZO "$dmg"
if [[ "$mode" == --candidate ]]; then
  codesign --force "${sign[@]}" "$dmg"
  codesign --verify --strict "$dmg"
fi
hdiutil verify -quiet "$dmg"
mkdir "$mount"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount" "$dmg" -quiet
[[ "$(readlink "$mount/Applications")" == /Applications ]]
ditto "$mount/$name.app" "$work/Installed.app"
codesign --verify --deep --strict "$work/Installed.app"
# Inspect the actual installed signature, after the final signing and disk image copy.
codesign -d --entitlements - --xml "$work/Installed.app" > "$work/signed.plist"
python3 - "$work/signed.plist" "$work/Installed.app/Contents/Info.plist" <<'PYTHON'
import plistlib, sys
from pathlib import Path
signed, info = [plistlib.loads(Path(p).read_bytes()) for p in sys.argv[1:]]
for device, usage in [('camera', 'NSCameraUsageDescription'), ('audio-input', 'NSMicrophoneUsageDescription')]:
    if signed.get('com.apple.security.device.' + device) is not True or not info.get(usage, '').strip():
        sys.exit('Missing permission in packaged app: ' + device)
PYTHON
cmp "$exe" "$work/Installed.app/Contents/MacOS/AutoFrameStudio"
hdiutil detach "$mount" -quiet
(cd "$out" && shasum -a 256 "$(basename "$dmg")" > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
if [[ "$mode" == --community ]]; then
  echo "Community build (ad-hoc signed, not notarized): $out"
else
  echo "Private rehearsal or candidate. Do not upload: $out"
fi
