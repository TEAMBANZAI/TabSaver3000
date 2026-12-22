#!/bin/zsh
# Builds build/TabSaver3000.app as a universal (Intel + Apple silicon) app for macOS 12 and later.
set -e
cd "${0:A:h}"
FINAL=build/TabSaver3000.app
# Assembled under a plain folder name, then moved into place complete. Otherwise Finder can
# notice the half-built app before its icon exists and keep showing a blank icon.
APP=build/staging
rm -rf "$APP" build/AppIcon.iconset
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

quiet() { "$@" 2> >(grep -v "xcodebuild\[" >&2) }   # hides Xcode plug-in noise

# The two architectures and the icon don't depend on each other, so build them side by side.
jobs=()
for arch in x86_64 arm64; do
  quiet xcrun swiftc -O -swift-version 5 -target $arch-apple-macos12.0 Sources/*.swift -o build/TabSaver3000-$arch &
  jobs+=($!)
done
{ quiet xcrun swiftc Resources/make_icon.swift -o build/make_icon && build/make_icon build/AppIcon.iconset } &
jobs+=($!)
for job in $jobs; do wait $job; done   # set -e stops here if any of them failed

quiet xcrun lipo -create build/TabSaver3000-{x86_64,arm64} -output "$APP/Contents/MacOS/TabSaver3000"
quiet xcrun strip -x "$APP/Contents/MacOS/TabSaver3000"
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp LICENSE.md "$APP/Contents/Resources/LICENSE.md"

codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

rm -rf "$FINAL"
mv "$APP" "$FINAL"
touch "$FINAL"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$FINAL"
rm -rf build/make_icon build/AppIcon.iconset build/TabSaver3000-{x86_64,arm64}
echo "Built $FINAL ($(du -sh "$FINAL" | cut -f1 | tr -d ' '), $(lipo -archs "$FINAL/Contents/MacOS/TabSaver3000"))"
