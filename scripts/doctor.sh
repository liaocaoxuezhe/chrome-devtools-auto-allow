#!/usr/bin/env bash
# 一键自检：判断 cdp-auto-allow 为什么没生效。
set -u

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT_DIR/CDP Auto Allow.app"
APP_BIN="$APP_DIR/Contents/MacOS/applet"
PLIST="$HOME/Library/LaunchAgents/com.local.cdp-auto-allow.plist"
DEBUG_LOG="/tmp/cdp-auto-allow.debug.log"

bold() { printf '\033[1m%s\033[0m\n' "$1"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
warn() { printf '  \033[33m!\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31m✗\033[0m %s\n' "$1"; }

bold "1. LaunchAgent"
if launchctl list com.local.cdp-auto-allow >/dev/null 2>&1; then
  PID=$(launchctl list com.local.cdp-auto-allow | awk -F'=' '/"PID"/{gsub(/[^0-9]/,"",$2);print $2}')
  STATUS=$(launchctl list com.local.cdp-auto-allow | awk -F'=' '/LastExitStatus/{gsub(/[^0-9-]/,"",$2);print $2}')
  if [[ -n "$PID" && "$PID" != "0" ]]; then
    ok "服务在运行 PID=$PID"
  else
    bad "服务已注册但没在运行 (LastExitStatus=$STATUS)"
  fi
else
  bad "未注册 LaunchAgent，先运行 scripts/install.sh"
fi

if [[ -f "$PLIST" ]]; then
  ok "plist: $PLIST"
else
  bad "缺少 $PLIST"
fi

echo
bold "2. App bundle"
if [[ -d "$APP_DIR" ]]; then
  APP_BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP_DIR/Contents/Info.plist" 2>/dev/null || echo "?")
  APP_LSBG=$(/usr/libexec/PlistBuddy -c "Print :LSBackgroundOnly" "$APP_DIR/Contents/Info.plist" 2>/dev/null || echo "missing")
  APP_SIG=$(codesign -dv "$APP_DIR" 2>&1 | awk -F= '/^Signature=/{print $2; exit}')
  if [[ "$APP_BUNDLE_ID" == "com.local.CDPAutoAllow" ]]; then
    ok "Bundle ID: $APP_BUNDLE_ID"
  else
    bad "Bundle ID 异常: $APP_BUNDLE_ID（应为 com.local.CDPAutoAllow）"
  fi
  if [[ "$APP_LSBG" == "true" ]]; then
    ok "LSBackgroundOnly=true（不会弹窗抢焦点）"
  else
    warn "LSBackgroundOnly=${APP_LSBG}（推荐 true）"
  fi
  if [[ "$APP_SIG" == "adhoc" ]]; then
    ok "签名: adhoc（LaunchAgent 跑这个 binary 即可）"
  else
    warn "签名: ${APP_SIG:-none}"
  fi
else
  bad "缺少 $APP_DIR，跑 scripts/install.sh 重建"
fi

echo
bold "3. Chrome 进程"
if pgrep -f "/Google Chrome.app/Contents/MacOS/Google Chrome" >/dev/null; then
  ok "Google Chrome 在运行"
else
  warn "Google Chrome 没在运行（脚本本身没问题，但暂时也没东西可点）"
fi

echo
bold "4. Accessibility 权限"

# 直接用 osascript 测 AX 状态。这是"当前 Terminal 上下文"的指示器，
# 不是 LaunchAgent 的——LaunchAgent 的权限是单独授予 CDP Auto Allow.app 的。
# 但如果这里都不通过，Accessibility 整体环境肯定有问题。
deactivate_result=$(/usr/bin/osascript <<'EOF' 2>&1
tell application "System Events"
  try
    if not (exists process "Google Chrome") then return "no-chrome"
    tell process "Google Chrome"
      try
        set n to count of (every window)
      on error e
        return "err:" & e
      end try
      return "count:" & n
    end tell
  on error e
    return "outer:" & e
  end try
end tell
EOF
)

activate_result=$(/usr/bin/osascript <<'EOF' 2>&1
tell application "Google Chrome" to activate
delay 0.5
tell application "System Events"
  try
    tell process "Google Chrome"
      try
        set n to count of (every window)
      on error e
        return "err:" & e
      end try
      return "count:" & n
    end tell
  on error e
    return "outer:" & e  & " | hint: 给当前 Terminal / osascript 授权辅助功能后可读"
  end try
end tell
EOF
)

case "$deactivate_result" in
  count:0)
    warn "Chrome 未激活时 count=0（脚本会自动激活后重试）"
    ;;
  count:*)
    ok "Chrome 未激活时也能读到 ${deactivate_result#count:} 个窗口"
    ;;
  no-chrome)
    warn "Chrome 不在运行，没法测权限"
    ;;
  *)
    bad "Terminal 的 osascript 调 System Events 失败: $deactivate_result"
    ;;
esac

case "$activate_result" in
  count:0)
    bad "激活 Chrome 后仍 count=0 → 当前 Terminal 没有 Accessibility 权限"
    ;;
  count:*)
    ok "激活 Chrome 后能读到 ${activate_result#count:} 个窗口"
    ;;
  *)
    bad "激活后调 System Events 失败: $activate_result"
    ;;
esac

echo
bold "5. CDP Auto Allow.app 的 Accessibility 授权（LaunchAgent 实际身份）"
echo "  LaunchAgent 跑的是 $APP_BIN"
echo "  它的 TCC 身份是 com.local.CDPAutoAllow（不是你 Terminal 的 osascript）"
echo "  请到 System Settings > Privacy & Security > Accessibility 确认："
echo "    1) 'CDP Auto Allow' 在列表里"
echo "    2) 它的开关是 ON"
echo "  如果不在：点 +, Cmd+Shift+G 粘贴:"
echo "    $APP_DIR"
echo

echo
bold "6. 当前最新日志（debug.log）"
if [[ -s "$DEBUG_LOG" ]]; then
  tail -n 15 "$DEBUG_LOG" | sed 's/^/  /'
else
  warn "$DEBUG_LOG 为空（脚本要么没跑，要么权限被拒后 do shell script 也写不进）"
fi

echo
bold "提示"
echo "  - 弹窗出现时脚本会尝试两种方式："
echo "    1) 读取弹窗文本并点击 Allow 按钮"
echo "    2) 如果弹窗是 Chrome 内部渲染的对话框（AXUnknown + 小尺寸），"
echo "       脚本会激活 Chrome 并发送 Return 键点击默认 Allow 按钮"
echo "  - 想立刻验证：在 Chrome 里触发一次 CDP 连接，"
echo "    然后跑 ./scripts/doctor.sh 看 debug.log"
echo "  - 实时跟随日志：tail -F $DEBUG_LOG"
