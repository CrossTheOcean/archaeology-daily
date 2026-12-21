#!/bin/bash
# 考古日报小组件 · 一键构建
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="${ARCHAEOLOGY_APP:-$SCRIPT_DIR/../build/考古日报.app}"
SRC="${ARCHAEOLOGY_SRC:-$SCRIPT_DIR}"
SUPPORT="${ARCHAEOLOGY_SUPPORT:-$HOME/Library/Application Support/考古日报}"
BIN="$APP/Contents/MacOS/ArchaeologyDaily"

echo "==> 准备目录"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$SUPPORT/cache" "$SUPPORT/logs"

echo "==> 写入 Info.plist / PkgInfo"
cp "$SRC/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> 编译"
cd "$SRC"
swiftc -O -wmo -swift-version 5 \
  -target arm64-apple-macos13.0 \
  -framework ServiceManagement \
  -o "$BIN" \
  main.swift AppDelegate.swift Models.swift ReportParser.swift LocalPaperResolver.swift \
  ReportStore.swift StatusItemController.swift CardPanel.swift \
  CardWebView.swift PopoverController.swift HTMLRenderer.swift UserPrefs.swift Log.swift \
  LoginItem.swift ReaderWindow.swift

echo "==> 部署资源"
cp "$SRC/theme.css" "$APP/Contents/Resources/theme.css"
if [ ! -f "$SUPPORT/theme.css" ]; then
  cp "$SRC/theme.css" "$SUPPORT/theme.css"
fi

echo "==> ad-hoc 签名"
# Documents 等目录由文件提供者（iCloud 等）管理，会在构建过程中反复写入
# com.apple.FinderInfo / com.apple.fileprovider.fpfs#P 等元数据，导致 codesign 报
# “resource fork, Finder information, or similar detritus not allowed”。
# 必须在签名前一次性清掉这些属性，再立即签名；xattr -cr 单独清不掉它们。
# 这些属性可能在签名后又被写回，因此清理+签名+校验做成一个可重试的原子步骤。
sign_bundle() {
  find "$APP" -name '.DS_Store' -delete 2>/dev/null || true
  find "$APP" -name '._*' -delete 2>/dev/null || true
  xattr -d com.apple.FinderInfo "$APP" 2>/dev/null || true
  xattr -d com.apple.fileprovider.fpfs#P "$APP" 2>/dev/null || true
  xattr -cr "$APP" 2>/dev/null || true
  codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1
  xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
  codesign --verify --deep --strict "$APP" >/dev/null 2>&1
}
signed=0
for attempt in 1 2 3 4 5 6 7 8; do
  if sign_bundle; then signed=1; break; fi
  sleep 0.5
done
if [ "$signed" != 1 ]; then
  echo "签名/校验失败，最后一次错误输出：" >&2
  codesign --force --sign - --timestamp=none "$APP" >&2 || true
  codesign --verify --deep --strict "$APP" >&2 || true
  echo "若提示 detritus/FinderInfo，是文件提供者元数据反复出现，请把构建产物放到非 iCloud 目录（如 /tmp）重试。" >&2
  exit 1
fi

echo "==> 校验"
codesign --verify --deep --strict "$APP"
codesign -dv "$APP" 2>&1
ls -l "$BIN"

echo "构建完成：$APP"

if [ "${1:-}" = "--reload" ]; then
  echo "构建脚本不执行进程切换。请用验收后的部署脚本保留旧包并启动新包。" >&2
  exit 2
fi
