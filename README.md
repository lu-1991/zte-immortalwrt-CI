# PonWrt CI — ZTE ZX279131 / ZX279132 / ZX279133

面向 **ZTE ZX279131 / ZX279132 / ZX279133** 系列 PON 光猫的 ImmortalWrt 云编译仓库。
本仓库只保存编译配置、补丁和 GitHub Actions 工作流；**编译时从云端拉取上游源码**，不把上游源码树搬进来。

默认上游：[czghzh/immortalwrt-wen](https://github.com/czghzh/immortalwrt-wen)（分支 `master`，Linux 6.18 / apk）。
云编译结构参考：[lu-1991/rtl9617c-openwrt-CI](https://github.com/lu-1991/rtl9617c-openwrt-CI)。

## 支持机型

| SoC | Profile | 设备 |
|-----|---------|------|
| ZX279131 | `zte_f7610u` | ZTE F7610U / F4610U |
| ZX279131 | `zte_f7610m0` | ZTE F7610M0 |
| ZX279132 | `zte_g7615-cmcc` | ZTE ZXHN G7615 (CMCC) |
| ZX279132 | `zte_g7615-ct` | ZTE ZXHN G7615 (CT) |
| ZX279132 | `zte_hx5-fm1pro` | ZTE HX5-FM1Pro |
| ZX279133 | `zte_g7611v2` | ZTE ZXHN G7611V2 |
| ZX279133 | `zte_g7615av5` | ZTE ZXHN G7615AV5 |

## 目录结构

```
.github/workflows/build.yml   # 云编译工作流（手动触发 + 每周日定时）
config/devices.json           # 机型清单：target/subtarget/profile（单一事实来源）
config/upstream.env           # 默认上游仓库与分支
config/feeds.txt              # 额外 feed（可选，每行：名称 URL [分支]）
configs/common.config         # 所有机型共用的基础包
configs/plugins-common.config # common 插件层
configs/plugins-all.config    # all 插件层
configs/overrides/            # 可选的机型专属配置（<profile>.config）
scripts/prepare-config.sh     # 生成 .config、应用 patches/ 与 files/
scripts/defconfig.sh          # 执行一次 defconfig 并校验机型
scripts/cache-stamps.sh       # 缓存恢复后的 stamp 处理与工具链指纹
scripts/local-build.sh        # 本地一键编译
diy-part1.sh / diy-part2.sh   # 编译前 / 配置后钩子
custom/                       # 本地扩展钩子（不改动工作流）
files/                        # 覆盖到上游源码 files/ 的自定义文件
patches/                      # 按上游相对路径放置的补丁
```

## 使用

1. Fork 或新建仓库并把本目录内容推送上去。
2. 进入 **Actions → Build PonWrt (ZX279131/132/133) → Run workflow**。
3. 触发参数：
   - `upstream_repo` / `upstream_ref`：本次临时指定的上游，留空用默认值。
   - `devices`：逗号分隔的 profile，留空编译全部 7 个机型。
   - `plugins`：`none` / `common` / `all`。
   - `scope`：`firmware` 编固件，`toolchain-only` 只预热工具链缓存。
   - `ignore_cache` / `upload_release` / `prune_release`：缓存与 Release 行为。

产物同时上传为 Actions artifact 和滚动更新的 Release（每个机型一个固定 tag，取文件名时间戳最新的那份刷机）。

## 后期改上游源码

**不用改工作流**，三选一（优先级从高到低）：

1. **单次临时改**：Run workflow 时填 `upstream_repo`（`owner/repo`）和 `upstream_ref`。
2. **长期改、不想动代码**：仓库 **Settings → Secrets and variables → Actions → Variables**，新建
   `UPSTREAM_REPO` 和 `UPSTREAM_REF`。之后所有编译（含定时任务）都用新值。
3. **跟着 git 版本走**：改 `config/upstream.env` 里的两行，提交推送即可。

换上游后若新源码改了 target 名或 profile 名，工作流会在编译前直接报错并列出新源码里可用的 profile；
按提示更新 `config/devices.json` 即可，不需要碰 `build.yml`。

## 加包 / 补丁 / 覆盖文件

- 所有机型都加包 → `configs/common.config`
- 插件档位 → `configs/plugins-common.config` / `configs/plugins-all.config`
- 单个机型 → `configs/overrides/<profile>.config`（不存在就新建）
- 额外插件源 → `config/feeds.txt`
- 补丁 → `patches/` 下按上游相对路径放置，例如 `patches/target/linux/zx279132/patches-6.18/xxx.patch`
- 覆盖文件（如 uci-defaults）→ `files/`
- 复杂定制 → `custom/diy-part1.local.sh` / `custom/diy-part2.local.sh`

## 缓存

工作流缓存 `staging_dir/host*` + `staging_dir/tool*`（工具链）、`.ccache`、`dl`（下载包）。
工具链是否重编由 `scripts/cache-stamps.sh` 写入的源码指纹决定，而不是单纯看 commit 是否命中；
上游真改了工具链构建输入才重编。GitHub Actions 缓存 7 天无访问会回收，定期跑一次定时任务即可保活。

## 本地编译

Ubuntu 22.04/24.04，非 root：

```bash
bash scripts/local-build.sh zte_g7615av5 none master
```

## 免责声明

刷写固件或修改 PON 参数可能导致设备变砖、运营商注册异常。操作前请完整备份原厂固件与校准/身份分区。
本项目仅用于开源研究与技术学习。
