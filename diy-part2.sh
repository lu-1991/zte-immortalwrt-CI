#!/usr/bin/env bash
# ================================================================
# diy-part2.sh —— 配置生成后的默认设置（.config 已写入、defconfig 之前）
#   1) 主机名 PonWrt-<机型> / 时区 CST-8 / Asia/Shanghai（99-ponwrt-defaults）
#   2) LuCI 默认语言 zh_cn（98-luci-lang-cn）
#   3) 默认主题 MaoFan + 失效主题回退（97-luci-theme-maofan）
# 如需自定义，在 custom/diy-part2.local.sh 中写。
# ================================================================
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # 脚本在仓库根目录
SRC="${BUILD_DIR:-$ROOT/openwrt}"
PROFILE="${PROFILE:-ponwrt}"

[ -d "$SRC" ] || { echo "::error::源码目录不存在: $SRC"; exit 1; }

# 主机名只用安全字符，去掉 zte_ 前缀并把下划线换成连字符
HOST=$(printf '%s' "$PROFILE" | sed 's/^zte_//' | tr '[:upper:]' '[:lower:]' | tr '_' '-')

mkdir -p "$SRC/files/etc/uci-defaults"

# ---- 1. 主机名 / 时区 / 首页 ----
DEF="$SRC/files/etc/uci-defaults/99-ponwrt-defaults"
cat > "$DEF" <<EOF
#!/bin/sh
[ -f /etc/config/system ] && {
  cur="\$(uci -q get system.@system[0].hostname)"
  case "\$cur" in
    ''|OpenWrt|ImmortalWrt) uci -q set system.@system[0].hostname='PonWrt-${HOST}' ;;
  esac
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
echo "✅ 默认设置: hostname=PonWrt-${HOST}, timezone=CST-8, homepage=/cgi-bin/luci"

# ---- 2. LuCI 默认语言 zh_cn ----
# 翻译包装好后只在语言下拉框注册 zh_cn，不会自动切换；仅在未设置或 auto 时写入，
# 不覆盖用户手选的语言。
LANG_DEF="$SRC/files/etc/uci-defaults/98-luci-lang-cn"
cat > "$LANG_DEF" <<'EOF'
#!/bin/sh
lang="$(uci -q get luci.main.lang)"
case "$lang" in
  ''|auto)
    uci -q set luci.main.lang='zh_cn'
    uci -q commit luci
    ;;
esac
exit 0
EOF
chmod +x "$LANG_DEF"
echo "✅ 默认语言 -> zh_cn"

# ---- 3. 默认主题 MaoFan（含升级后失效主题回退）----
# 主题包自带的 30-luci-theme-maofan 只注册 luci.themes.Maofan，不切换默认；
# 这里处理全新安装与保留配置升级：当前主题为空 / bootstrap / 已卸载时，
# 把 mediaurlbase 指回 MaoFan（/luci-static/maofan）。
THEME_DEF="$SRC/files/etc/uci-defaults/97-luci-theme-maofan"
rm -f "$SRC/files/etc/uci-defaults/97-luci-theme-carbon"   # 清理旧 Carbon 回退脚本
cat > "$THEME_DEF" <<'EOF'
#!/bin/sh
changed=0
need_default=0

cur="$(uci -q get luci.main.mediaurlbase 2>/dev/null || true)"
case "$cur" in
  ''|'/luci-static/bootstrap'|'/luci-static/bootstrap-dark')
    need_default=1 ;;
  /luci-static/*)
    d="${cur#/luci-static/}"
    [ -d "/www/luci-static/${d%%/*}" ] || need_default=1 ;;
  *)
    need_default=1 ;;
esac

# 清理已卸载主题的残留注册项
for name in $(uci -q show luci.themes 2>/dev/null | sed -n 's/^luci\.themes\.\([^=]*\)=.*/\1/p'); do
  b="$(uci -q get "luci.themes.$name" 2>/dev/null || true)"
  case "$b" in
    /luci-static/*)
      d="${b#/luci-static/}"
      if [ ! -d "/www/luci-static/${d%%/*}" ]; then
        uci -q delete "luci.themes.$name"
        changed=1
      fi ;;
  esac
done

if [ "$need_default" = 1 ]; then
  uci -q set luci.themes.Maofan='/luci-static/maofan'
  uci -q set luci.main.mediaurlbase='/luci-static/maofan'
  changed=1
fi
[ "$changed" = 1 ] && uci -q commit luci
exit 0
EOF
chmod +x "$THEME_DEF"
echo "✅ 默认主题 -> MaoFan (/luci-static/maofan)，含失效主题回退"

if [ -f "$ROOT/custom/diy-part2.local.sh" ]; then
  echo "运行 custom/diy-part2.local.sh"
  BUILD_DIR="$SRC" PROFILE="$PROFILE" bash "$ROOT/custom/diy-part2.local.sh"
fi

echo "🎉 diy-part2.sh 完成"
