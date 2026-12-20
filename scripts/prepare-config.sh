#!/usr/bin/env bash
# 为单个机型生成 .config（不执行 defconfig，校验交给 defconfig.sh）
# 用法: prepare-config.sh <profile> [plugins-mode]
# 依赖: jq；必须在 feeds update/install 之后运行
set -euo pipefail

PROFILE="${1:?Usage: prepare-config.sh <profile> [none|common|all]}"
MODE="${2:-none}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${BUILD_DIR:-$ROOT/openwrt}"
DEVICES="$ROOT/config/devices.json"

[ -d "$SRC" ] || { echo "::error::源码目录不存在: $SRC"; exit 1; }
[ -f "$DEVICES" ] || { echo "::error::缺少 $DEVICES"; exit 1; }

ROW=$(jq -c --arg p "$PROFILE" '.[] | select(.profile == $p)' "$DEVICES")
[ -n "$ROW" ] || { echo "::error::config/devices.json 中找不到 profile: $PROFILE"; exit 1; }
TARGET=$(printf '%s' "$ROW" | jq -r '.target')
SUBTARGET=$(printf '%s' "$ROW" | jq -r '.subtarget')

COMMON="$ROOT/configs/common.config"
DEVICE="$ROOT/configs/${PROFILE}.config"
OVERRIDE="$ROOT/configs/overrides/${PROFILE}.config"

[ -f "$COMMON" ] || { echo "::error::缺少 $COMMON"; exit 1; }

# 始终层 + 机型层（机型层可选，设备默认包已由上游 image Makefile 提供）
: > "$SRC/.config"
cat "$COMMON" >> "$SRC/.config"
[ -f "$DEVICE" ] && cat "$DEVICE" >> "$SRC/.config"
[ -f "$OVERRIDE" ] && { cat "$OVERRIDE" >> "$SRC/.config"; echo "已叠加机型定制: $OVERRIDE"; }

# 插件档位
case "$MODE" in
  common|all)
    cat "$ROOT/configs/plugins-common.config" >> "$SRC/.config"
    echo "已叠加 common 插件层"
    ;;
esac
case "$MODE" in
  all)
    cat "$ROOT/configs/plugins-all.config" >> "$SRC/.config"
    echo "已叠加 all 插件层"
    ;;
esac

# 唯一一次写入 target / subtarget / device 选择
sed -i -E "/^CONFIG_TARGET_${TARGET}_/d" "$SRC/.config"
{
  echo "CONFIG_TARGET_${TARGET}=y"
  echo "CONFIG_TARGET_${TARGET}_${SUBTARGET}=y"
  echo "CONFIG_TARGET_${TARGET}_${SUBTARGET}_DEVICE_${PROFILE}=y"
} >> "$SRC/.config"

# patches/ 下按上游相对路径覆盖补丁
if [ -d "$ROOT/patches" ]; then
  while IFS= read -r -d '' patch; do
    rel="${patch#"$ROOT/patches/"}"
    mkdir -p "$SRC/$(dirname "$rel")"
    cp "$patch" "$SRC/$rel"
    echo "应用补丁: $rel"
  done < <(find "$ROOT/patches" -type f ! -name '.gitkeep' ! -name 'README.md' -print0)
fi

# files/ 覆盖层
if [ -d "$ROOT/files" ]; then
  mkdir -p "$SRC/files"
  cp -r "$ROOT/files/." "$SRC/files/"
  echo "已复制 files/ 覆盖层"
fi

echo "配置已生成: ${TARGET}/${SUBTARGET} :: ${PROFILE} (plugins=${MODE})"
