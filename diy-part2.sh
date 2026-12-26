#!/usr/bin/env bash
# ================================================================
# diy-part2.sh —— 配置生成后的默认设置（.config 已写入、defconfig 之前）
#   1) 主机名 <机型型号名> / 时区 CST-8 / Asia/Shanghai / 无线 2.4G+5G 分开命名（99-ponwrt-defaults）
#   2) LuCI 默认语言 zh_cn（99-zz-luci-lang-cn）
#   3) 默认主题 XxStyle + 失效主题回退（99-zz-luci-theme-xxstyle）
#
# 【执行顺序约定】uci-defaults 按文件名字典序执行。上游 99-default-settings
# 首次开机会把 mediaurlbase 设为 Bootstrap、lang 设为 auto，因此这里的两份
# 脚本用 99-zz- 前缀排在 99-default-settings 之后，确保覆盖回 XxStyle + zh_cn。
# 如需自定义，在 custom/diy-part2.local.sh 中写。
# ================================================================
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # 脚本在仓库根目录
SRC="${BUILD_DIR:-$ROOT/openwrt}"
PROFILE="${PROFILE:-ponwrt}"

[ -d "$SRC" ] || { echo "::error::源码目录不存在: $SRC"; exit 1; }

# 按机型 profile 映射规范型号名作主机名（hostname 不允许空格，用连字符）
case "$PROFILE" in
  zte_f7610u)     MODEL='F7610U' ;;
  zte_f7610m0)    MODEL='F7610M0' ;;
  zte_g7615-cmcc) MODEL='G7615-CMCC' ;;
  zte_g7615-ct)   MODEL='G7615-CT' ;;
  zte_hx5-fm1pro) MODEL='HX5-FM1Pro' ;;
  zte_g7611v2)    MODEL='G7611V2' ;;
  zte_g7615av5)   MODEL='G7615AV5' ;;
  *)              MODEL=$(printf '%s' "$PROFILE" | sed 's/^zte_//' | tr '[:lower:]' '[:upper:]' | tr '_' '-') ;;
esac
SSID_2G="${MODEL}_2.4g"
SSID_5G="${MODEL}_5G"

mkdir -p "$SRC/files/etc/uci-defaults"

# 清理旧命名脚本，避免缓存里残留导致重复/乱序执行
rm -f "$SRC/files/etc/uci-defaults/97-luci-theme-carbon" \
      "$SRC/files/etc/uci-defaults/97-luci-theme-maofan" \
      "$SRC/files/etc/uci-defaults/97-luci-theme-default" \
      "$SRC/files/etc/uci-defaults/98-luci-lang-cn" \
      "$SRC/files/etc/uci-defaults/99-zz-luci-theme-maofan"

# ---- 1. 主机名 / 时区 / 首页 / 无线名称 ----
# 无线 SSID 由 zmesh 接管：zmeshd 启动时调用 sync-local-wifi，把 zmesh.global 同步到
# /etc/config/wireless，因此这里改 zmesh.global 而非直接改 wireless，否则会被覆盖。
# 仅在仍为默认值（ZMesh / PonWrt-*）时写入，不覆盖用户已自定义的 WiFi 名。
DEF="$SRC/files/etc/uci-defaults/99-ponwrt-defaults"
cat > "$DEF" <<EOF
#!/bin/sh
[ -f /etc/config/system ] && {
  cur="\$(uci -q get system.@system[0].hostname)"
  case "\$cur" in
    ''|OpenWrt|ImmortalWrt|PonWrt-*) uci -q set system.@system[0].hostname='${MODEL}' ;;
  esac
  uci -q set system.@system[0].timezone='CST-8'
  uci -q set system.@system[0].zonename='Asia/Shanghai'
  uci -q commit system
}
[ -f /etc/config/uhttpd ] && {
  uci -q set uhttpd.main.homepage='/cgi-bin/luci'
  uci -q commit uhttpd
}
[ -f /etc/config/zmesh ] && {
  zssid="\$(uci -q get zmesh.global.ssid)"
  case "\$zssid" in
    ''|ZMesh|PonWrt-2.4G|PonWrt-5G)
      uci -q set zmesh.global.ssid='${SSID_2G}'
      uci -q set zmesh.global.smart_connect='0'
      uci -q set zmesh.global.ssid_5g='${SSID_5G}'
      uci -q commit zmesh
      ;;
  esac
}
exit 0
EOF
chmod +x "$DEF"
echo "✅ 默认设置: hostname=${MODEL}, timezone=CST-8, wifi=${SSID_2G} / ${SSID_5G} (smart_connect=0)"

# ---- 2. LuCI 默认语言 zh_cn（排在 99-default-settings 之后）----
# 翻译包装好后只在语言下拉框注册 zh_cn，不会自动切换；仅在未设置或 auto 时写入，
# 不覆盖用户手选的语言。上游 99-default-settings 会把 lang 设成 auto，故用
# 99-zz- 前缀在其后执行，把 auto 改回 zh_cn。
LANG_DEF="$SRC/files/etc/uci-defaults/99-zz-luci-lang-cn"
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

# ---- 3. 默认主题 XxStyle（含升级后失效主题回退，排在 99-default-settings 之后）----
# 这里处理全新安装与保留配置升级：当前主题为空 / bootstrap / 已卸载时，
# 把 mediaurlbase 指回 XxStyle（/luci-static/xxstyle）。
# 上游 99-default-settings 首次开机把 mediaurlbase 设为 Bootstrap，本脚本用
# 99-zz- 前缀随后执行，命中 '/luci-static/bootstrap' 分支改回 XxStyle。
DEF_THEME_NAME='XxStyle'
DEF_THEME_BASE='/luci-static/xxstyle'
THEME_DEF="$SRC/files/etc/uci-defaults/99-zz-luci-theme-xxstyle"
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
  uci -q set luci.themes.__DEF_THEME_NAME__=__DEF_THEME_BASE__
  uci -q set luci.main.mediaurlbase=__DEF_THEME_BASE__
  changed=1
fi
[ "$changed" = 1 ] && uci -q commit luci
exit 0
EOF
sed -i "s|__DEF_THEME_NAME__|${DEF_THEME_NAME}|g; s|__DEF_THEME_BASE__|${DEF_THEME_BASE}|g" "$THEME_DEF"
chmod +x "$THEME_DEF"
echo "✅ 默认主题 -> ${DEF_THEME_NAME} (${DEF_THEME_BASE})，含失效主题回退"

if [ -f "$ROOT/custom/diy-part2.local.sh" ]; then
  echo "运行 custom/diy-part2.local.sh"
  BUILD_DIR="$SRC" PROFILE="$PROFILE" bash "$ROOT/custom/diy-part2.local.sh"
fi

echo "🎉 diy-part2.sh 完成"
