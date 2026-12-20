#!/usr/bin/env bash
# 配置生成后的默认设置钩子：时区 / 主机名 / LuCI 语言等
# 如需自定义，在 custom/diy-part2.local.sh 中写。
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${BUILD_DIR:-$ROOT/openwrt}"
PROFILE="${PROFILE:-ponwrt}"

[ -d "$SRC" ] || { echo "::error::源码目录不存在: $SRC"; exit 1; }

# 主机名只用安全字符，去掉 zte_ 前缀并把下划线换成连字符
HOST=$(printf '%s' "$PROFILE" | sed 's/^zte_//' | tr '[:upper:]' '[:lower:]' | tr '_' '-')

mkdir -p "$SRC/files/etc/uci-defaults"
DEF="$SRC/files/etc/uci-defaults/99-ponwrt-defaults"
cat > "$DEF" <<EOF
#!/bin/sh
[ -f /etc/config/system ] && {
  uci -q set system.@system[0].hostname='PonWrt-${HOST}'
  uci -q set system.@system[0].timezone='CST-8'
  uci -q set system.@system[0].zonename='Asia/Shanghai'
  uci -q commit system
}
[ -f /etc/config/uhttpd ] && {
  uci -q set uhttpd.main.homepage='/cgi-bin/luci'
  uci -q commit uhttpd
}
exit 0
EOF
chmod +x "$DEF"
echo "已写入默认设置: hostname=PonWrt-${HOST}, timezone=CST-8"

if [ -f "$ROOT/custom/diy-part2.local.sh" ]; then
  echo "运行 custom/diy-part2.local.sh"
  BUILD_DIR="$SRC" PROFILE="$PROFILE" bash "$ROOT/custom/diy-part2.local.sh"
fi
