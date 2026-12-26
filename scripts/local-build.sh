#!/usr/bin/env bash
# 本地一键编译（Ubuntu 22.04/24.04，非 root）
# 用法: bash scripts/local-build.sh <profile> [plugins-mode] [ref]
set -euo pipefail
PROFILE="${1:?Usage: local-build.sh <profile> [none|common|all] [ref]}"
MODE="${2:-none}"
REF="${3:-master}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [ ! -f "$ROOT/config/upstream.env" ]; then
  echo "缺少 config/upstream.env"; exit 1
fi
. "$ROOT/config/upstream.env"
REF="${3:-${UPSTREAM_REF:-master}}"

if [ ! -d "$ROOT/openwrt/.git" ]; then
  git clone "https://github.com/${UPSTREAM_REPO}.git" -b "$REF" --depth=1 "$ROOT/openwrt"
fi
cd "$ROOT/openwrt"
./scripts/feeds update -a
./scripts/feeds install -a

cd "$ROOT"
BUILD_DIR="$ROOT/openwrt" bash scripts/prepare-config.sh "$PROFILE" "$MODE"
BUILD_DIR="$ROOT/openwrt" PROFILE="$PROFILE" DIY_PLUGINS="$MODE" bash diy-part1.sh
BUILD_DIR="$ROOT/openwrt" PROFILE="$PROFILE" bash diy-part2.sh

ROW=$(jq -c --arg p "$PROFILE" '.[] | select(.profile == $p)' config/devices.json)
TARGET=$(printf '%s' "$ROW" | jq -r '.target')
SUBTARGET=$(printf '%s' "$ROW" | jq -r '.subtarget')
bash scripts/defconfig.sh "$ROOT/openwrt" "$TARGET" "$SUBTARGET" "$PROFILE"

cd "$ROOT/openwrt"
make download -j"$(nproc)" || make download -j1
make -j"$(nproc)" || make -j1 V=s
echo "固件目录: $ROOT/openwrt/bin/targets/${TARGET}/${SUBTARGET}"
