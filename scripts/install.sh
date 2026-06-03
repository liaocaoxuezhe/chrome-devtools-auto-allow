#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT_DIR/CDP Auto Allow.app"
SCPT_SRC="$ROOT_DIR/scripts/cdp-auto-allow.scpt"
PLIST_SRC="$ROOT_DIR/launchd/com.local.cdp-auto-allow.plist"
PLIST_DST="$HOME/Library/LaunchAgents/com.local.cdp-auto-allow.plist"
BUNDLE_ID="com.local.CDPAutoAllow"
PLIST_BUDDY="/usr/libexec/PlistBuddy"

# --- 是否需要重建 app bundle ---
# hash 文件存在 bundle 外，避免破坏代码签名
SCPT_HASH=$(md5 -q "$SCPT_SRC" 2>/dev/null || md5sum "$SCPT_SRC" | cut -d' ' -f1)
HASH_FILE="$ROOT_DIR/.script-hash"
NEED_BUILD=true

if [[ -d "$APP_DIR" ]] && codesign --verify "$APP_DIR" 2>/dev/null; then
  if [[ -f "$HASH_FILE" && "$(cat "$HASH_FILE")" == "$SCPT_HASH" ]]; then
    NEED_BUILD=false
  fi
fi

if $NEED_BUILD; then
  echo "==> Building app bundle from $SCPT_SRC"
  rm -rf "$APP_DIR"
  osacompile -o "$APP_DIR" "$SCPT_SRC" >/dev/null

  "$PLIST_BUDDY" -c "Add :CFBundleIdentifier string $BUNDLE_ID" "$APP_DIR/Contents/Info.plist" 2>/dev/null \
    || "$PLIST_BUDDY" -c "Set :CFBundleIdentifier $BUNDLE_ID" "$APP_DIR/Contents/Info.plist"

  # NSUIElement=true：隐藏 Dock 图标，同时仍然接收 aevt/oapp 事件
  # （LSBackgroundOnly 会阻止 on run 被调用，不能用）
  "$PLIST_BUDDY" -c "Add :NSUIElement bool true" "$APP_DIR/Contents/Info.plist" 2>/dev/null \
    || "$PLIST_BUDDY" -c "Set :NSUIElement true" "$APP_DIR/Contents/Info.plist"
  "$PLIST_BUDDY" -c "Delete :LSBackgroundOnly" "$APP_DIR/Contents/Info.plist" 2>/dev/null || true

  # ad-hoc 签名
  codesign --force --deep --sign - "$APP_DIR" >/dev/null
  codesign --verify --verbose "$APP_DIR" >/dev/null

  # 记录当前脚本 hash（存在 bundle 外，不影响代码签名）
  echo "$SCPT_HASH" > "$HASH_FILE"

  REBUILT=true
else
  echo "==> App bundle up-to-date (script unchanged), skipping rebuild"
  REBUILT=false
fi

# 杀掉旧 applet（避免重载时 open -W 挂接到旧进程）
pkill -f "$APP_DIR/Contents/MacOS/applet" 2>/dev/null || true
sleep 0.5

# 部署 plist
echo "==> Installing LaunchAgent"
mkdir -p "$HOME/Library/LaunchAgents"
sed -e "s#__APP_DIR__#$APP_DIR#g" "$PLIST_SRC" > "$PLIST_DST"
launchctl unload "$PLIST_DST" >/dev/null 2>&1 || true
launchctl load "$PLIST_DST"

cat <<EOF

Installed and started:
  $PLIST_DST

Running as:
  open -W "$APP_DIR"
  (Bundle ID: $BUNDLE_ID)

EOF

if $REBUILT; then
  cat <<EOF
*** App bundle was rebuilt (script changed) ***
TCC CDHash 已变化，需要重新授权 Accessibility：

  System Settings > Privacy & Security > Accessibility
  1) 找到并删除旧的 "CDP Auto Allow" 条目（如有）
  2) 点 + → Cmd+Shift+G → 粘贴：
       $APP_DIR
  3) 打开开关

授权后 LaunchAgent 会自动重启，无需再跑 install.sh。
EOF
else
  echo "App bundle 未变化，TCC 授权保持有效，无需重新授权。"
fi

cat <<EOF

Logs:
  /tmp/cdp-auto-allow.debug.log

Uninstall:
  $ROOT_DIR/scripts/uninstall.sh
EOF
