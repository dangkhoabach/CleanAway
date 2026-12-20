#!/usr/bin/env bash
# Draws every page of the window and the menu bar panel to PNG files, in
# English and light and in Vietnamese and dark, from a home folder of sample
# files made for it: the pages never show your own files.
#   ./scripts/render-pages.sh <output folder> [<sample home folder>]
# The sample home is made before the app starts (the window measures the junk
# locations as it opens), and removed afterwards unless you gave its path.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="${1:?usage: $0 <output folder> [<sample home folder>]}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
if [ -n "${2:-}" ]; then
  HOME_DIR="$2"; KEEP_HOME=1
  [ -z "$(ls -A "$HOME_DIR" 2>/dev/null)" ] || { echo "Error: $HOME_DIR is not empty." >&2; exit 1; }
  mkdir -p "$HOME_DIR"
else
  HOME_DIR="$(mktemp -d)"; KEEP_HOME=0
fi
HOME_DIR="$(cd "$HOME_DIR" && pwd)"
DERIVED="$(mktemp -d)"
cleanup() {
  # The test host was registered with Launch Services when it was built.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
    -u "$DERIVED/Build/Products/Debug/CleanAway.app" 2>/dev/null || true
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
    -u "$DERIVED/Build/Products/Debug/CleanAway.app/Contents/Frameworks/Sparkle.framework/Versions/B/Updater.app" 2>/dev/null || true
  rm -rf "$DERIVED"
  [ "$KEEP_HOME" = 1 ] || rm -rf "$HOME_DIR"
}
trap cleanup EXIT

# A file of the given size in MB that takes the space it says.
sample() {
  mkdir -p "$(dirname "$HOME_DIR/$2")"
  head -c "$(( $1 * 1048576 ))" /dev/urandom > "$HOME_DIR/$2"
}
sample 48 "Library/Caches/com.example.Sketchbook/cache.db"
sample 22 "Library/Caches/com.example.Reader/pages.bin"
sample 9 "Library/Caches/org.example.Weather/tiles.bin"
sample 14 "Library/Logs/Sketchbook/sketchbook.log"
sample 64 "Library/Developer/Xcode/DerivedData/Weather-abcdefghijkl/Build/app.o"
sample 31 ".npm/_cacache/content-v2/sha512/sample"
sample 12 ".Trash/Old Notes.zip"
for project in Developer/garden-planner Developer/recipe-box; do
  sample 40 "$project/node_modules/left-pad/index.js"
  echo '{ "name": "sample" }' > "$HOME_DIR/$project/package.json"
done
# Untouched for four months, so the projects count as old.
find "$HOME_DIR/Developer" -exec touch -t 202608010000 {} +
sample 120 "Downloads/Holiday Video.mov"
mkdir -p "$HOME_DIR/Movies"
cp "$HOME_DIR/Downloads/Holiday Video.mov" "$HOME_DIR/Movies/Holiday Video copy.mov"
sample 6 "Downloads/Installer.dmg"
# Two backups of one made-up iPhone, the older one archived, and an iPad's.
backup() {
  local folder="$HOME_DIR/Library/Application Support/MobileSync/Backup/$1"
  mkdir -p "$folder"
  cat > "$folder/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Device Name</key><string>$2</string><key>Product Name</key><string>$3</string>
<key>Product Version</key><string>$4</string><key>Last Backup Date</key><date>$5</date>
<key>Unique Identifier</key><string>$6</string>
</dict></plist>
PLIST
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>IsEncrypted</key><%s/></dict></plist>' "$7" > "$folder/Manifest.plist"
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>SnapshotState</key><string>finished</string></dict></plist>' > "$folder/Status.plist"
  sample "$8" "Library/Application Support/MobileSync/Backup/$1/0a/0a1b2c3d4e5f"
}
backup 00008110-000A1B2C3D4E5F60 "Alex's iPhone" "iPhone 15 Pro" 18.2 2026-12-12T09:30:00Z 00008110-000A1B2C3D4E5F60 true 180
backup 00008110-000A1B2C3D4E5F60-20260901-101500 "Alex's iPhone" "iPhone 15 Pro" 17.6 2026-09-01T10:15:00Z 00008110-000A1B2C3D4E5F60 true 150
backup 00008103-001122334455667A "Studio iPad" "iPad Pro" 18.1 2026-11-20T18:00:00Z 00008103-001122334455667A false 90

TEST_RUNNER_CLEANAWAY_RENDER_DIR="$OUT" TEST_RUNNER_CFFIXED_USER_HOME="$HOME_DIR" \
  xcodebuild test -project CleanAway.xcodeproj -scheme CleanAwayApp -destination "platform=macOS" \
  -derivedDataPath "$DERIVED" -only-testing:CleanAwayAppTests/RenderTests -quiet
echo "Pages in $OUT"
