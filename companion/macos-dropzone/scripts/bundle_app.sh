#!/bin/bash
set -euo pipefail
project="$(cd "$(dirname "$0")/.." && pwd)"
destination="${1:-$project/dist}"
app="$destination/SessionNoteDropZone.app"
if [[ -e "$app" || -L "$app" ]]; then
  echo "目标已存在，请换一个输出目录：$app" >&2
  exit 1
fi
build=(--package-path "$project" -c release)
if [[ -n "${SWIFT_SCRATCH_PATH:-}" ]]; then
  build+=(--scratch-path "$SWIFT_SCRATCH_PATH")
fi
swift build "${build[@]}"
bin="$(swift build "${build[@]}" --show-bin-path)"
mkdir -p "$destination"
# 同步盘可能给 .app 自动附加 Finder 信息，先在本机临时目录签名。
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
app="$stage/SessionNoteDropZone.app"
mkdir "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/SessionNoteDropZone" "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>org.sessionnote.dropzone</string>
  <key>CFBundleName</key><string>SessionNoteDropZone</string>
  <key>CFBundleDisplayName</key><string>会话笔记</string>
  <key>CFBundleExecutable</key><string>SessionNoteDropZone</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSDocumentsFolderUsageDescription</key><string>在你选择的目录中保存和打开会话笔记。</string>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
mv "$app" "$destination/"
printf '%s\n' "$destination/SessionNoteDropZone.app"
