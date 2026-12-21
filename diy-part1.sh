#!/usr/bin/env bash
# ================================================================
# diy-part1.sh —— 源码准备阶段：注入外部包 + 打补丁
#
# 运行时机：feeds update/install 之后、defconfig 之前；工作目录 = 源码根目录。
#
# 【关键约定】外部包要真正装进固件必须同时满足两点：
#   1) 拷进已注册 feed 并建 package/feeds/<feed>/<pkg> 符号链接，
#      否则 apk 索引（PACKAGE_SUBDIRS）扫不到 —— package/custom 不在扫描列表；
#   2) configs/*.config 里有对应的 CONFIG_PACKAGE_<包名>=y。
#   feeds install 读的是 update 阶段的旧索引，新拷入的包不在其中，会静默跳过，
#   所以这里一律手动 ln -sfn 建符号链接。
#
# 注入内容（与 plugins 档位无关，始终执行）：
#   - MaoFan 主题与仪表盘   huladabang/luci-theme-maofan（默认主题）
#     luci-theme-maofan / luci-app-maofan -> luci feed
#     maofan-data / maofan-stun           -> packages feed
#   - lumen         xxosdev/luci-app-lumen       -> luci feed（common 档勾选）
#   - ttyd 1.7.7 + libwebsockets 5.1 启动即退出修复补丁（条件应用）
#   - libffi 3.8.3 开发头文件安装修复（移除失效的 fficonfig.h 复制）
#   - zmesh + luci-app-zmesh  fxfall/ZWRT 的 package/fxfall/zmesh（稀疏拉取，
#     zmesh -> packages feed，luci-app-zmesh -> luci feed）
# 如需其它自定义，写在 custom/diy-part1.local.sh，避免改动本文件。
# ================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # 脚本在仓库根目录
SRC="${BUILD_DIR:-$ROOT/openwrt}"

[ -d "$SRC" ] || { echo "::error::源码目录不存在: $SRC"; exit 1; }

echo "=========================================="
echo "源码准备 (diy-part1.sh)"
echo "=========================================="

# ---------- 通用函数 ----------
# 浅克隆；$1=url $2=目标目录 $3=分支（可空=默认分支）
clone() {
  local url="$1" dir="$2" br="${3:-}"
  if [ -n "$br" ]; then
    git clone --depth 1 -b "$br" "$url" "$dir" >/dev/null 2>&1
  else
    git clone --depth 1 "$url" "$dir" >/dev/null 2>&1
  fi
}

# 稀疏克隆只取指定子目录；$1=url $2=目标目录 $3=分支 $4...=要取的路径
clone_sparse() {
  local url="$1" dir="$2" br="$3"; shift 3
  git clone --depth 1 --filter=blob:none --sparse -b "$br" "$url" "$dir" >/dev/null 2>&1 || return 1
  git -C "$dir" sparse-checkout set "$@" >/dev/null 2>&1
}

# luci feed 是否已就绪
pkg_ready() { [ -f "package/feeds/luci/$1/Makefile" ]; }

# 拷包进 luci feed 并建符号链接；$1=含 Makefile 的源目录 $2=包名
inject_luci_pkg() {
  local src="$1" name="$2" feed_dir="feeds/luci/extra"
  if pkg_ready "$name"; then
    echo "跳过 $name：luci feed 符号链接已就绪"
    return 0
  fi
  if [ ! -f "$src/Makefile" ]; then
    echo "::warning::$name 无 Makefile，跳过注入"
    return 0
  fi
  mkdir -p "$feed_dir" package/feeds/luci
  rm -rf "package/custom/$name"   # 清理旧缓存里错误注入的副本
  [ -d "$feed_dir/$name" ] || cp -r "$src" "$feed_dir/$name"
  ln -sfn "../../../$feed_dir/$name" "package/feeds/luci/$name"
  if [ -f "package/feeds/luci/$name/Makefile" ]; then
    echo "✅ $name -> $feed_dir/$name (+ luci feed 符号链接)"
  else
    echo "::error::$name 符号链接无效，包可能装不进固件"
  fi
}

# 把外部包目录注入指定 feed 并建符号链接（刷新已有副本）
# $1=含 Makefile 的源目录 $2=包目录名 $3=feed 名（luci / packages）
inject_feed_pkg() {
  local src="$1" name="$2" feed="$3" feed_dir="feeds/$3/extra"
  if [ ! -f "$src/Makefile" ]; then
    echo "::warning::$name 无 Makefile，跳过注入"
    return 0
  fi
  mkdir -p "$feed_dir" "package/feeds/$feed"
  rm -rf "$feed_dir/$name"
  cp -r "$src" "$feed_dir/$name"
  ln -sfn "../../../$feed_dir/$name" "package/feeds/$feed/$name"
  if [ -f "package/feeds/$feed/$name/Makefile" ]; then
    echo "✅ $name -> $feed_dir/$name (+ $feed feed 符号链接)"
  else
    echo "::error::$name 符号链接无效，包可能装不进固件"
  fi
}

cd "$SRC"

# ---- 1. MaoFan（猫点饭）主题与仪表盘（始终层，默认主题）----
# 来源 huladabang/luci-theme-maofan 的 packages/，共 4 个包：
#   luci-theme-maofan（主题外壳） / luci-app-maofan（仪表盘页面） -> luci feed
#   maofan-data（ucode 采集器 + rpcd 后端） / maofan-stun（NAT 探测） -> packages feed
# 依赖 ucode/rpcd/luci-base 上游均已有；默认选中项见 configs/common.config。
# 另外一个主题备注：https://github.com/cheneylaw/luci-theme-lusion
if ! pkg_ready luci-theme-maofan; then
  MTMP="$(mktemp -d)/maofan"
  if clone_sparse "https://github.com/huladabang/luci-theme-maofan.git" "$MTMP" "main" "packages"; then
    inject_feed_pkg "$MTMP/packages/luci-theme-maofan" "luci-theme-maofan" "luci"
    inject_feed_pkg "$MTMP/packages/luci-app-maofan" "luci-app-maofan" "luci"
    inject_feed_pkg "$MTMP/packages/maofan-data" "maofan-data" "packages"
    inject_feed_pkg "$MTMP/packages/maofan-stun" "maofan-stun" "packages"
  else
    echo "::warning::MaoFan 主题拉取失败，固件将回退默认主题"
  fi
fi

# ---- 2. lumen（common 档在 plugins-common.config 勾选）----
if ! pkg_ready luci-app-lumen; then
  TMP="$(mktemp -d)/lumen"
  if clone "https://github.com/xxosdev/luci-app-lumen" "$TMP" "main"; then
    inject_luci_pkg "$TMP" "luci-app-lumen"
  else
    echo "::warning::lumen 拉取失败，common/all 档可能缺该包"
  fi
fi

# ---- 3. ttyd 修复：libwebsockets 5.1 下启动后立即退出 ----
# immortalwrt packages 若仍是 ttyd 1.7.7-r1 + libwebsockets 5.1.0，会打印
# "Listening on port: 7681" 后立即退出（openwrt/packages#31418）。仅在版本
# 精确匹配时打补丁并提升 PKG_RELEASE，其他版本跳过。
TTYD_PATCH="$ROOT/scripts/ttyd/110-run-libuv-loop-directly.patch"
if [ -f "$TTYD_PATCH" ]; then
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
    cp "$TTYD_PATCH" "$ttyd_dir/patches/110-run-libuv-loop-directly.patch"
    sed -i 's/^PKG_RELEASE:=1$/PKG_RELEASE:=2/' "$ttyd_dir/Makefile"
    echo "✅ ttyd 已打 libwebsockets 5.1 修复补丁 -> $ttyd_dir"
  done
fi

# ---- 4. libffi 3.8.3 InstallDev 找不到 fficonfig.h ----
# 上游 czghzh/immortalwrt-wen 的 libffi Makefile 仍保留旧版复制语句：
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

# ---- 5. zmesh + luci-app-zmesh（Mesh 控制器与 LuCI，默认启用）----
# 来源 fxfall/ZWRT（分支 next）的 package/fxfall/zmesh。ZWRT 整树（7.x 内核）
# 与当前上游（6.18）差异太大，不做整树替换，只稀疏拉取该子树：
#   zmesh/zmesh          -> packages feed（zmeshd-ir / zmeshd / zmesh-ctl）
#   zmesh/luci-app-zmesh -> luci feed（依赖 luci-base + rpcd-mod-ucode）
# ip-bridge 由上游 iproute2 自带子包提供；默认选中项见 configs/common.config。
if ! pkg_ready luci-app-zmesh; then
  ZTMP="$(mktemp -d)/zwrt"
  if clone_sparse "https://github.com/fxfall/ZWRT.git" "$ZTMP" "next" "package/fxfall/zmesh"; then
    inject_feed_pkg "$ZTMP/package/fxfall/zmesh/zmesh" "zmesh" "packages"
    inject_feed_pkg "$ZTMP/package/fxfall/zmesh/luci-app-zmesh" "luci-app-zmesh" "luci"
  else
    echo "::warning::zmesh 拉取失败（fxfall/ZWRT@next），固件将缺少 ZMesh"
  fi
fi

# ---- 6. 用户本地扩展钩子 ----
if [ -f "$ROOT/custom/diy-part1.local.sh" ]; then
  echo "运行 custom/diy-part1.local.sh"
  BUILD_DIR="$SRC" bash "$ROOT/custom/diy-part1.local.sh"
else
  echo "未发现 custom/diy-part1.local.sh，跳过"
fi

echo "🎉 diy-part1.sh 完成"
