#!/usr/bin/env bash
# 运行一次 make defconfig，并校验 target/subtarget/profile 是否真正选中
# 用法: defconfig.sh <源码目录> <target> <subtarget> <profile>
set -euo pipefail

SRC="${1:-$PWD}"
TARGET="${2:?missing target}"
SUBTARGET="${3:?missing subtarget}"
PROFILE="${4:?missing profile}"
cd "$SRC"

make defconfig

grep -q "^CONFIG_TARGET_${TARGET}=y" .config || {
  echo "::error::目标平台未选中 CONFIG_TARGET_${TARGET}=y —— 上游可能已改 target 名"; exit 1; }
grep -q "^CONFIG_TARGET_${TARGET}_${SUBTARGET}=y" .config || {
  echo "::error::Subtarget 未选中 CONFIG_TARGET_${TARGET}_${SUBTARGET}=y"; exit 1; }

SYMBOL="CONFIG_TARGET_${TARGET}_${SUBTARGET}_DEVICE_${PROFILE}"
grep -q "^${SYMBOL}=y" .config || {
  echo "::error::机型未选中 ${SYMBOL}=y —— 请检查 config/devices.json 与上游 profile"; exit 1; }

N=$(grep -c '^CONFIG_TARGET_.*_DEVICE_.*=y' .config || true)
if [ "$N" -ne 1 ]; then
  echo "::error::应只选中 1 个机型，实际 $N 个"
  grep '^CONFIG_TARGET_.*_DEVICE_.*=y' .config || true
  exit 1
fi

echo "配置校验通过: ${SYMBOL}=y"
