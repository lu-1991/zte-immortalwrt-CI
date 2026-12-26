#!/usr/bin/env bash
# ================================================================
# diy-part1.sh —— 源码准备阶段：打补丁 + 注入外部包
#
# 运行时机：feeds update/install 之后、defconfig 之前；工作目录 = 源码根目录。
# 由 workflow 的 plugins 输入注入 MODE（DIY_PLUGINS / PLUGINS），共四种取值：
#   none（默认）   ttyd 补丁 + libffi 修复 + XxStyle 主题 + ZMesh 套件 + zmesh-agent
#   common        above + KMS(vlmcsd) + lumen + lucky（前端 + 后端）
#   all           above + ddns-go + PLUGINS 表全部插件及其后端依赖
#   <包名列表>     始终层 + 显式指定的插件（空格分隔，如 "luci-app-tailscale"）
#
# 【关键约定】外部包要真正装进固件必须同时满足：
#   1) 拷进已注册 feed 并建 package/feeds/<feed>/<pkg> 符号链接，
#      否则 apk 索引（PACKAGE_SUBDIRS）扫不到 —— package/custom 不在扫描列表；
#   2) configs/*.config 中存在对应的 CONFIG_PACKAGE_<包名>=y。
#   另注：./scripts/feeds install 读的是 feeds update 阶段的旧索引，动态拷入的
#   新包不在其中，会静默跳过、不建符号链接，因此本脚本一律手动 ln。
#
# 插件拉取逻辑对齐 lu-1991/Taurus-openwrt-CI；保留 zte 上游的 libffi 修复与
# custom/diy-part1.local.sh 本地钩子，不含 RTL9617C 平台专用包。
# ================================================================

set -u

# ---------- 全局配置 ----------
MODE="${DIY_PLUGINS:-${PLUGINS:-none}}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # 脚本在仓库根目录
SRC="${BUILD_DIR:-$ROOT/openwrt}"
[ -d "$SRC" ] || { echo "::error::源码目录不存在: $SRC"; exit 1; }
cd "$SRC"

echo "=========================================="
echo "拉取可选插件 (diy-part1.sh): ${MODE}"
echo "=========================================="

# ================================================================
# 第一部分：通用函数
# ================================================================

# 浅克隆仓库；$1=url $2=目标目录 $3=分支（可空则用默认分支）
clone() {
  local url="$1" dir="$2" br="${3:-}"
  if [ -n "$br" ]; then
    git clone --depth 1 -b "$br" "$url" "$dir" >/dev/null 2>&1
  else
    git clone --depth 1 "$url" "$dir" >/dev/null 2>&1
  fi
}

# 源码树中是否已存在同名包；同时识别实体目录与 feeds install 建的符号链接
pkg_present() { find package -maxdepth 6 \( -type d -o -type l \) -name "$1" 2>/dev/null | grep -q .; }

# 【luci feed 模式】拷包进 luci feed 并建符号链接，使其进入 apk 索引
# $1=含 Makefile 的源目录  $2=包名  $3=feed 内目录（默认 feeds/luci/extra）
inject_luci_pkg() {
  local src="$1" name="$2" feed_dir="${3:-feeds/luci/extra}"
  if [ -f "package/feeds/luci/$name/Makefile" ]; then
    echo "跳过 $name：luci feed 符号链接已就绪"
    return 0
  fi
  [ -f "$src/Makefile" ] || { echo "::warning::$name 无 Makefile，跳过"; return 0; }
  mkdir -p "$feed_dir" package/feeds/luci
  rm -rf "package/custom/$name"   # 清理旧缓存里错误注入的副本，避免同名包重复
  [ -d "$feed_dir/$name" ] || cp -r "$src" "$feed_dir/$name"
  ln -sfn "../../../$feed_dir/$name" "package/feeds/luci/$name"
  if [ -f "package/feeds/luci/$name/Makefile" ]; then
    echo "✅ $name -> $feed_dir/$name (+ luci feed 符号链接)"
  else
    echo "::error::$name 符号链接无效，包可能装不进固件"
  fi
}

# 【packages feed 模式】拷包进 packages feed 并建符号链接
# $1=含 Makefile 的源目录  $2=包名  $3=feed 内子目录（如 net）
inject_packages_pkg() {
  local src="$1" name="$2" feed_dir="feeds/packages/$3"
  if [ -d "$feed_dir/$name" ] && [ -e "package/feeds/packages/$name" ]; then
    echo "跳过 $name：packages feed 目录与符号链接均已就绪"
    return 0
  fi
  [ -f "$src/Makefile" ] || {
    echo "::warning::$name 源文件缺失，跳过（apk install 可能报 no such package）"
    return 0
  }
  mkdir -p "$feed_dir" package/feeds/packages
  rm -rf "package/custom/$name"   # 清理旧缓存里错误注入的副本，避免同名包重复
  [ -d "$feed_dir/$name" ] || cp -r "$src" "$feed_dir/$name"
  ln -sfn "../../../$feed_dir/$name" "package/feeds/packages/$name"
  if [ -f "package/feeds/packages/$name/Makefile" ]; then
    echo "✅ $name: $feed_dir + package 符号链接就绪"
  else
    echo "::error::$name 符号链接无效，依赖将缺失"
  fi
}

# ================================================================
# 第二部分：始终层（与 MODE 无关，三档都执行）
# ================================================================

# ---- 2.1 ttyd 修复：libwebsockets 5.1.0 下启动后立即退出 ----
# 上游 feed 锁定的 packages 提交里 ttyd 仍是 1.7.7-r1，搭配 libwebsockets
# 5.1.0 时会打印 "Listening on port: 7681" 后立即退出（openwrt/packages#31418），
# LuCI 终端因此提示连接被拒绝。这里按上游修复补丁并提升 PKG_RELEASE；
# 若后续 feed 已自带修复则跳过。
TTYD_FIX_PATCH="$ROOT/scripts/ttyd/110-run-libuv-loop-directly.patch"
if [ -f "$TTYD_FIX_PATCH" ]; then
  for ttyd_dir in $(find feeds -maxdepth 4 -type d -name ttyd 2>/dev/null); do
    [ -f "$ttyd_dir/Makefile" ] || continue
    grep -q '^PKG_NAME:=ttyd$' "$ttyd_dir/Makefile" || continue
    if [ -f "$ttyd_dir/patches/110-run-libuv-loop-directly.patch" ]; then
      echo "跳过 ttyd 修复：feed 已自带补丁 ($ttyd_dir)"
      continue
    fi
    grep -q '^PKG_VERSION:=1\.7\.7$' "$ttyd_dir/Makefile" || continue
    grep -q '^PKG_RELEASE:=1$' "$ttyd_dir/Makefile" || continue
    mkdir -p "$ttyd_dir/patches"
    cp "$TTYD_FIX_PATCH" "$ttyd_dir/patches/110-run-libuv-loop-directly.patch"
    sed -i 's/^PKG_RELEASE:=1$/PKG_RELEASE:=2/' "$ttyd_dir/Makefile"
    echo "✅ ttyd 已打 libwebsockets 5.1 修复补丁 -> $ttyd_dir"
  done
fi

# ---- 2.2 XxStyle 主题 4 件套（luci feed，默认主题）----
# xxosdev/luci-theme-xxstyle，主题外壳 + 家庭网络仪表盘 + ucode 采集器 + STUN 探测；
# 默认主题切换由 diy-part2.sh 的 99-zz-luci-theme-xxstyle 负责。
XXSTYLE_PKGS="luci-theme-xxstyle luci-app-xxstyle xxstyle-data xxstyle-stun"
XX_FEED_DIR="feeds/luci/xxstyle-suite"
need_xxstyle=0
for p in $XXSTYLE_PKGS; do [ -f "package/feeds/luci/$p/Makefile" ] || need_xxstyle=1; done
if [ "$need_xxstyle" -eq 1 ]; then
  xxtmp="$(mktemp -d)/xxstyle"
  if clone "https://github.com/xxosdev/luci-theme-xxstyle" "$xxtmp" "main" && [ -d "$xxtmp/packages" ]; then
    for p in $XXSTYLE_PKGS; do
      inject_luci_pkg "$xxtmp/packages/$p" "$p" "$XX_FEED_DIR"
    done
  else
    echo "::warning::XxStyle 套件拉取失败，固件将不含 xxstyle 主题"
  fi
else
  echo "XxStyle 4 件套 luci feed 符号链接已齐全，跳过拉取"
fi

# ---- 2.3 libffi 3.8.3 InstallDev 找不到 fficonfig.h ----
# wen 上游的 libffi Makefile 仍保留旧版复制语句：
#   $(CP) $(PKG_BUILD_DIR)/$(GNU_TARGET_NAME)*/fficonfig.h $(1)/usr/include/
# libffi 3.8.x 不再把 fficonfig.h 放到该目录，导致 InstallDev 失败。
# OpenWrt 官方 master 已移除这三行；ffi.h 只包含 ffitarget.h，不依赖 fficonfig.h。
LIBFFI_MK="$SRC/package/libs/libffi/Makefile"
if [ -f "$LIBFFI_MK" ] && grep -q 'fficonfig\.h' "$LIBFFI_MK"; then
  python3 - "$LIBFFI_MK" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
old = "\t$(CP) \\\n\t\t$(PKG_BUILD_DIR)/$(GNU_TARGET_NAME)*/fficonfig.h \\\n\t\t$(1)/usr/include/\n"
if old in s:
    open(p, "w").write(s.replace(old, ""))
    print("✅ libffi 已移除失效的 fficonfig.h 复制语句")
else:
    print("::warning::fficonfig.h 格式不匹配，请人工检查 libffi Makefile")
PY
fi

# ---- 2.4 ZMesh 跨厂商 Mesh 套件 + zmesh-agent（luci + packages feed，始终层）----
# xxosdev/zmesh：luci-app-zmesh 前端（luci feed）+ zmesh/ 目录下的单 Makefile
#   定义 zmeshd / zmeshd-ir / zmesh-ctl / zmesh-mod-* 等包（packages feed）；
# xxosdev/zmesh-agent：zmesh-agent 受控端微代理（packages feed），纯 C11 零外部库依赖；
#   与本机 zmeshd 运行时自动互斥（controller 角色下 agent 退让），可同时编译进固件。
ZM_LUCI_OK=0
ZM_PKG_OK=0
ZM_AGENT_OK=0
[ -f "package/feeds/luci/luci-app-zmesh/Makefile" ] && ZM_LUCI_OK=1
[ -f "package/feeds/packages/zmesh/Makefile" ] && ZM_PKG_OK=1
[ -f "package/feeds/packages/zmesh-agent/Makefile" ] && ZM_AGENT_OK=1
if [ "$ZM_LUCI_OK" -eq 0 ] || [ "$ZM_PKG_OK" -eq 0 ]; then
  zmtmp="$(mktemp -d)/zmesh"
  if clone "https://github.com/xxosdev/zmesh" "$zmtmp" "main"; then
    inject_luci_pkg "$zmtmp/luci-app-zmesh" "luci-app-zmesh" "feeds/luci/zmesh-suite"
    inject_packages_pkg "$zmtmp/zmesh" "zmesh" "net"
  else
    echo "::warning::zmesh 拉取失败，固件将不含 zmeshd/luci-app-zmesh"
  fi
else
  echo "跳过 zmesh：luci-app-zmesh + zmesh 符号链接已就绪"
fi
if [ "$ZM_AGENT_OK" -eq 0 ]; then
  zamt="$(mktemp -d)/zmesh-agent"
  if clone "https://github.com/xxosdev/zmesh-agent" "$zamt" "main"; then
    inject_packages_pkg "$zamt/zmesh-agent" "zmesh-agent" "net"
  else
    echo "::warning::zmesh-agent 拉取失败，固件将不含 zmesh-agent"
  fi
else
  echo "跳过 zmesh-agent：zmesh-agent 符号链接已就绪"
fi

# ================================================================
# 第三部分：模式分流
# ================================================================
if [ "$MODE" = "none" ] || [ -z "$MODE" ]; then
  echo "none 模式：仅注入 XxStyle 主题套件 + ZMesh 套件 + zmesh-agent，不拉任何可选插件"
else
# ================================================================
# 第四部分：common / all 层
# ================================================================

# ---- 4.1 KMS（vlmcsd）—— common / all ----
# 上游 feed 不带时，从 immortalwrt 官方源补齐前后端；前端进 luci feed、后端进 packages feed。
case "$MODE" in
  common|all)
    if ! pkg_present luci-app-vlmcsd || ! pkg_present vlmcsd; then
      vltmp="$(mktemp -d)/vlmcsd"
      if clone "https://github.com/immortalwrt/luci" "$vltmp/luci" "master"; then
        inject_luci_pkg "$vltmp/luci/applications/luci-app-vlmcsd" luci-app-vlmcsd
      fi
      if clone "https://github.com/immortalwrt/packages" "$vltmp/pkgs" "master"; then
        inject_packages_pkg "$vltmp/pkgs/net/vlmcsd" vlmcsd net
      fi
    fi
    ;;
esac

# ---- 4.2 lumen —— common / all ----
# 与 XxStyle 同走 luci feed，不能放 package/custom。
case "$MODE" in
  common|all)
    if [ ! -f "package/feeds/luci/luci-app-lumen/Makefile" ]; then
      lmtmp="$(mktemp -d)/lumen"
      if clone "https://github.com/xxosdev/luci-app-lumen" "$lmtmp" "main"; then
        inject_luci_pkg "$lmtmp" "luci-app-lumen"
      else
        echo "::warning::luci-app-lumen 拉取失败，跳过"
      fi
    fi
    ;;
esac

# ---- 4.3 ddns-go —— 仅 all ----
# xxosdev monorepo，含前端 luci-app-ddns-go + 后端 ddns-go；上游缺时补齐。
if [ "$MODE" = "all" ]; then
  if ! pkg_present luci-app-ddns-go || ! pkg_present ddns-go; then
    ddtmp="$(mktemp -d)/ddnsgo"
    if clone "https://github.com/xxosdev/luci-app-ddns-go" "$ddtmp" "main"; then
      inject_luci_pkg "$ddtmp/luci-app-ddns-go" luci-app-ddns-go
      inject_packages_pkg "$ddtmp/ddns-go" ddns-go net
    else
      echo "::warning::ddns-go 拉取失败，跳过"
    fi
  fi
fi

# ---- 4.4 插件清单：名称|仓库|分支|子目录（可空）----
# all 模式全量启用；common 模式只拉 lucky；自定义包名模式只拉显式列出的包。
PLUGINS="
luci-app-openclash|https://github.com/vernesong/OpenClash|master|luci-app-openclash
luci-app-mosdns|https://github.com/sbwml/luci-app-mosdns|v5|luci-app-mosdns
luci-app-smartdns|https://github.com/pymumu/luci-app-smartdns|master|
luci-app-tailscale|https://github.com/asvow/luci-app-tailscale|main|
luci-app-openlist2|https://github.com/sbwml/luci-app-openlist2|main|luci-app-openlist2
luci-app-lucky|https://github.com/sirpdboy/luci-app-lucky|main|luci-app-lucky
luci-app-owq-wol|https://github.com/isalikai/luci-app-owq-wol|main|
luci-app-watchdog|https://github.com/sirpdboy/luci-app-watchdog|main|luci-app-watchdog
luci-app-taskplan|https://github.com/sirpdboy/luci-app-taskplan|main|luci-app-taskplan
luci-app-easytier|https://github.com/EasyTier/luci-app-easytier|main|luci-app-easytier
luci-app-nikki|https://github.com/nikkinikki-org/OpenWrt-nikki|main|luci-app-nikki
"

case "$MODE" in
  common) ENABLED="luci-app-lucky" ;;
  all)    ENABLED=$(printf '%s\n' "$PLUGINS" | cut -d'|' -f1 | tr '\n' ' ') ;;
  *)      ENABLED="$MODE" ;;   # 自定义包名模式
esac

# 插件表全是 luci-app-* 前端，统一注入 luci feed（源码树已有同名包则 inject 内部跳过）
add_plugin() {
  local name="$1" url="$2" br="$3" sub="$4"
  if [ -f "package/feeds/luci/$name/Makefile" ] || pkg_present "$name"; then
    echo "跳过 $name：源码树已存在同名包"
    return 0
  fi
  local tmp src=""
  tmp="$(mktemp -d)/src"
  if ! clone "$url" "$tmp" "$br"; then
    echo "::warning::$name 拉取失败，跳过"
    return 0
  fi
  if [ -n "$sub" ] && [ -f "$tmp/$sub/Makefile" ]; then
    src="$tmp/$sub"
  elif [ -f "$tmp/$name/Makefile" ]; then
    src="$tmp/$name"
  elif [ -f "$tmp/Makefile" ]; then
    src="$tmp"
  fi
  if [ -z "$src" ]; then
    echo "::warning::$name 未找到 Makefile，跳过"
    return 0
  fi
  inject_luci_pkg "$src" "$name"
}

while IFS='|' read -r name url br sub; do
  [ -z "$name" ] && continue
  case " $ENABLED " in
    *" $name "*) add_plugin "$name" "$url" "$br" "$sub" ;;
  esac
done <<EOF
$PLUGINS
EOF

# ---- 4.5 monorepo 后端依赖（packages feed）----
# 这几个前端的 LUCI_DEPENDS 指向同仓库的后端包，需一并注入。
# lucky：前端 LUCI_DEPENDS:=+lucky
case " $ENABLED " in
  *" luci-app-lucky "*)
    tmp="$(mktemp -d)/lucky"
    if clone https://github.com/sirpdboy/luci-app-lucky "$tmp" main \
       && [ -f "$tmp/lucky/Makefile" ]; then
      inject_packages_pkg "$tmp/lucky" lucky net
    fi
    ;;
esac

# watchdog：前端依赖 watchdog 本体
case " $ENABLED " in
  *" luci-app-watchdog "*)
    tmp="$(mktemp -d)/wd"
    if clone https://github.com/sirpdboy/luci-app-watchdog "$tmp" main \
       && [ -f "$tmp/watchdog/Makefile" ]; then
      inject_packages_pkg "$tmp/watchdog" watchdog net
    fi
    ;;
esac

# nikki：luci-app-nikki -> nikki -> mihomo 虚拟包，需 nikki 核心 + mihomo-meta
case " $ENABLED " in
  *" luci-app-nikki "*)
    tmp="$(mktemp -d)/nikki"
    if clone https://github.com/nikkinikki-org/OpenWrt-nikki "$tmp" main; then
      for p in nikki mihomo-meta; do
        inject_packages_pkg "$tmp/$p" "$p" net
      done
    else
      echo "::warning::nikki 依赖包拉取失败，luci-app-nikki 可能编译失败"
    fi
    ;;
esac
fi   # end common/all 层

# ---- 5. 用户本地扩展钩子 ----
if [ -f "$ROOT/custom/diy-part1.local.sh" ]; then
  echo "运行 custom/diy-part1.local.sh"
  BUILD_DIR="$SRC" MODE="$MODE" bash "$ROOT/custom/diy-part1.local.sh"
else
  echo "未发现 custom/diy-part1.local.sh，跳过"
fi

echo "🎉 diy-part1.sh 完成"
