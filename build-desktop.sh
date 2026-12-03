#!/bin/sh
set -eu
cd "$(dirname "$0")"
contents="${YIGAO_APP_PATH:-译稿.app}/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources/skills/translate-docx"
swiftc -parse-as-library -module-cache-path "${TMPDIR:-/tmp}/yigao-swift-cache" Desktop.swift FilePreview.swift Glossary.swift ModelSettings.swift MessageInput.swift -o "$contents/MacOS/YiGao"
cp planner.mjs desktop_worker.py "$contents/Resources/"
rsync -a --exclude __pycache__ --exclude '*.pyc' skills/translate-docx/ "$contents/Resources/skills/translate-docx/"
for tool in skills/translate-docx/scripts/*.py; do
    ln -sfn "$tool" "$contents/Resources/${tool##*/}"
done
rsync -a node_modules/ "$contents/Resources/node_modules/"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>YiGao</string>
<key>CFBundleIdentifier</key><string>local.fanyi.yigao</string>
<key>CFBundleName</key><string>译稿</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
