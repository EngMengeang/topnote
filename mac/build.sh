#!/bin/bash
# Builds TopNote.app and TopNote.dmg, for Apple and Intel Macs. Run: bash mac/build.sh
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/mac; app="$out/TopNote.app"; parts=build/parts
version=$(sed -n 's/^VERSION = "\([0-9.]*\)".*/\1/p' settings.py)
rm -rf "$out"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/app/web" "$parts"

# Python, the same one for both kinds of Mac
part() {  # kind, sha256
  local file="$parts/python-$1.tgz" from=https://github.com/astral-sh/python-build-standalone/releases/download/20261215
  [ -f "$file" ] || curl -fsSL --retry 3 -o "$file" "$from/cpython-3.12.16%2B20261215-$1-apple-darwin-install_only_stripped.tar.gz"
  echo "$2  $file" | shasum -a 256 -c - >/dev/null || { rm -f "$file"; echo "python-$1 is not the file we expected"; exit 1; }
  rm -rf "${parts:?}/$1"; mkdir "$parts/$1"; tar xzf "$file" -C "$parts/$1"
}
part aarch64 608715a9847420a9928bdf8d2fb8138b85fdd688880a5f957c25513160597255 & one=$!
part x86_64 c6383b7e07bfda82bde259e716b1a66b57e794601bc883c4a60a14d5685fa995 & two=$!
for a in arm64 x86_64; do swiftc -O -target "$a-apple-macosx14.0" bar/*.swift -o "$parts/bar-$a" & done
wait $one; wait $two; wait
lipo -create "$parts/bar-arm64" "$parts/bar-x86_64" -output "$app/Contents/MacOS/TopNote"
strip -x "$app/Contents/MacOS/TopNote"
py="$app/Contents/Resources/python"; mkdir -p "$py/bin" "$py/lib"
cp -R "$parts/aarch64/python/lib/python3.12" "$py/lib/"
cp "$parts/aarch64/python/bin/python3.12" "$py/bin/"
(cd "$py/lib/python3.12" && rm -rf tkinter idlelib ensurepip lib2to3 pydoc_data site-packages turtledemo test config-* turtle.py lib-dynload/_tkinter* lib-dynload/_xxtest* && find . -name __pycache__ -prune -exec rm -rf {} +)
find "$py" -type f \( -name '*.so' -o -name python3.12 \) | while read -r file; do
  lipo -create "$file" "$parts/x86_64/python/${file#"$py/"}" -output "$file.both" && mv "$file.both" "$file" && chmod 755 "$file"
done

# TopNote itself
cp ./*.py "$app/Contents/Resources/app/"; cp -R web/* "$app/Contents/Resources/app/web/"
cp brand/icon.icns "$app/Contents/Resources/TopNote.icns"
"$py/bin/python3.12" -B -E -s -m compileall -q --invalidation-mode unchecked-hash "$app/Contents/Resources/app" "$py/lib/python3.12"
sed "s/@VERSION@/$version/g" mac/Info.plist > "$app/Contents/Info.plist"; plutil -lint -s "$app/Contents/Info.plist"

# The seal. Not signed by a registered company, so a Mac asks once before it opens a downloaded copy.
find "$py" -type f \( -name '*.so' -o -name python3.12 \) -print0 | xargs -0 codesign --force -s - 2>/dev/null
codesign --force -s - --options runtime "$app"  # runtime: no other program can slip its code into TopNote
codesign --verify --strict --deep "$app"

# The window where you drag it to Applications
mkdir "$out/disk"; cp -R "$app" "$out/disk/"; ln -s /Applications "$out/disk/Applications"
hdiutil create -quiet -volname TopNote -srcfolder "$out/disk" -fs HFS+ -format ULFO -ov build/TopNote.dmg
rm -rf "$out/disk"
echo "TopNote $version: app $(du -sh "$app" | cut -f1), TopNote.dmg $(du -h build/TopNote.dmg | cut -f1)"
