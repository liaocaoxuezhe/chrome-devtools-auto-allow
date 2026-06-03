#!/usr/bin/env bash
# 一键打开 System Settings → Accessibility 并提示需要授权的 app bundle
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT_DIR/CDP Auto Allow.app"

# 跳转到 Accessibility 设置页
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" 2>/dev/null \
  || open "x-apple.systempreferences:com.apple.preference.security" 2>/dev/null \
  || open "/System/Applications/System Settings.app"

cat <<EOF

════════════════════════════════════════════════════════════════
 Accessibility 授权引导
════════════════════════════════════════════════════════════════

 已尝试打开：系统设置 → 隐私与安全性 → 辅助功能

 请在系统设置里：

   1. 点左侧 "辅助功能"（Accessibility）
   2. 在右侧列表里找到旧的 "CDP Auto Allow"（如有），删除它
   3. 点右侧的 "+" 按钮
   4. 按 Cmd+Shift+G，输入：
        $APP_DIR
   5. 点 "打开"（Open）
   6. 把新加的开关打开（ON）

 授权后等待 5 秒，查看日志：
   tail -F /tmp/cdp-auto-allow.debug.log

────────────────────────────────────────────────────────────────
 为什么需要重新授权？

 install.sh 重建 app 后，app 的 CDHash（代码签名哈希）会变。
 TCC.db 按 CDHash 匹配授权条目，旧条目不再匹配新 binary。

 从本次版本起，install.sh 仅在脚本内容变化时重建 app，
 平时 install.sh 不会改变 CDHash，授权不会失效。
════════════════════════════════════════════════════════════════
EOF
