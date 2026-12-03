#!/bin/bash
# Build on a Mac of the architecture being distributed.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
deps="${YIGAO_BUILD_DEPS:-$HOME/.local/share/yigao/dependencies}"
python_root="${YIGAO_PYTHON_ROOT:-$deps/python}"
office="${YIGAO_OFFICE_APP:-/Applications/LibreOffice.app}"
if [[ -z "${YIGAO_OFFICE_APP:-}" && -d "$deps/native/libreoffice-headless/libreoffice/LibreOfficeDev.app" ]]; then
    office="$deps/native/libreoffice-headless/libreoffice/LibreOfficeDev.app"
fi
node="${YIGAO_NODE:-$(command -v node || true)}"
[[ -x "$python_root/bin/python3" ]] || { echo "请将 YIGAO_PYTHON_ROOT 指向可迁移的 Python 安装目录。" >&2; exit 1; }
[[ -x "$office/Contents/MacOS/soffice" ]] || { echo "请安装 LibreOffice 或设置 YIGAO_OFFICE_APP。" >&2; exit 1; }
[[ -x "$node" ]] || { echo "请安装 Node.js 或设置 YIGAO_NODE。" >&2; exit 1; }
arch=$(uname -m)
mkdir -p dist
stage=$(mktemp -d "${TMPDIR:-/tmp}/yigao-package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/image/译稿.app"
runtime="$app/Contents/Resources/runtime"
mkdir -p "$runtime/python/bin" "$runtime/python/lib"
YIGAO_APP_PATH="$app" sh build-desktop.sh
pyver=$("$python_root/bin/python3" -c 'import sys; print("%d.%d"%sys.version_info[:2])')
cp -L "$python_root/bin/python3" "$runtime/python/bin/python3"
cp "$python_root/lib/libpython$pyver.dylib" "$runtime/python/lib/"
rsync -a --exclude site-packages --exclude __pycache__ "$python_root/lib/python$pyver/" "$runtime/python/lib/python$pyver/"
# Copy only the installed document libraries and their declared transitive dependencies.
"$python_root/bin/python3" packaging/copy-doc-libs.py "$runtime/python/lib/python$pyver/site-packages"
cp -L "$node" "$runtime/node"
cp "$(dirname "$node")/../LICENSE" "$runtime/Node-LICENSE"
ditto "$office" "$runtime/LibreOffice.app"
ln -s /Applications "$stage/image/Applications"
# Validate relocation before compression; no developer home or external PATH entries.
mkdir -p "$stage/empty-home"
env -i HOME="$stage/empty-home" PATH=/usr/bin:/bin TMPDIR="$stage" "$runtime/python/bin/python3" -B packaging/smoke.py "$app"
out="$root/dist/译稿-macOS-$arch.dmg"
hdiutil create -quiet -volname "译稿" -srcfolder "$stage/image" -format UDZO "$stage/package.dmg"
hdiutil verify "$stage/package.dmg" >/dev/null
mv -f "$stage/package.dmg" "$out"
shasum -a 256 "$out" > "$out.sha256"
echo "$out"
