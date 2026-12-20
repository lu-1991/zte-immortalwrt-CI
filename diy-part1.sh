#!/usr/bin/env bash
# 编译前的扩展钩子：拉外部插件 / 注册额外 feed / 打补丁都放这里。
# 如需自定义，优先在 custom/diy-part1.local.sh 中写，避免改动工作流。
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${BUILD_DIR:-$ROOT/openwrt}"

echo "== diy-part1: 基础钩子 =="
if [ -f "$ROOT/custom/diy-part1.local.sh" ]; then
  echo "运行 custom/diy-part1.local.sh"
  BUILD_DIR="$SRC" bash "$ROOT/custom/diy-part1.local.sh"
else
  echo "未发现 custom/diy-part1.local.sh，跳过额外插件拉取"
fi
