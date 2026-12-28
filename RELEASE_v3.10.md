# Release v3.10 — Y900 13 澎湃 4 移植版 综合修复

面向 **联想拯救者 Y900 13（TB522FU / sun）** 刷入 **小米 Pad 8 Pro HyperOS 4.0.6.0（Android 17）移植版** 的整套系统修复模块。本 Release **只提供最新版模块**，历史版本不再单独发行。

- 模块：`y900_hyperos4_fix` **v3.10**（versionCode 3100）
- 底包：ZUXOS 2.5.10.076 ｜ Root：SukiSU Nova / KernelSU
- 作者：7-Shadow

## v3.10 改了什么

**息屏 supervisor 不再调 `settings`**——上一版把最重的几个耗电源干掉之后，剩下的就是「每 5 秒一个 `cmd` 进程」这类细碎唤醒。

- `bin/aon_watch.sh` 息屏分支**完全不调用** `settings` / `getprop`（每次调用都是一次 `cmd` 进程唤醒，且 gaze 设置只在亮屏有意义）。
- `gaze` 复查只在亮屏时进行，约 60 秒一次，并对失败容错（开机早期 `settings` 未就绪的报错直接忽略，下一轮再查），不再把报错刷进 `aon.log`。
- `init` 守护状态检查在息屏静置后降到约 30 秒一次；亮屏恢复 daemon 后计数归零、重新计时。
- 清理设备上误建的异常模块目录 `/data/adb/modules/y900_hyperos4_fix\r`（目录名带回车符），部署脚本加入同前缀目录兜底清理，正常目录不受影响。

实测（屏幕保持熄灭静置）：CPU 忙时累计 305 ticks / 20 秒（8 核总算力约 1.9%，v3.9 为 1046 ticks / 30 秒 ≈ 4.4%）、`settings` 进程 30 秒内 0 次、`aon_evt` 无增长；按亮后 8 秒内 daemon 自动恢复，再息屏 8 秒内被杀掉且无残留。

## 累计修复时间线（v2.5 → v3.10）

| 版本 | 修的问题 | 关键做法 |
|---|---|---|
| v2.5 | 开机极暗、重启变竖屏、HDR 滑条半截失效、抖音/B 站无声、电池容量校验 | 亮度锁 40% 并防重置、三点重复锁横屏、52 点 `sdrHdrRatioMap`、关闭 Dolby HT 崩溃路径、12700mAh RRO 只校验 |
| v2.6 | 66W 头只跑 20 几瓦 | SELinux 放行 `usb/real_type`、启用快充开关、关游戏慢充、解硬限流 |
| v2.7 / v2.8 | 说明文档过长、可读性差 | module.prop 描述收口，功能不变 |
| v2.9 | 账号/云模块与本模块改同一批组件 | 拆出 `Y900_AccountCloud_Fix`，本模块只留 `com.miui.analytics` 快照 |
| v3.0 | 注视功能 UID 漂移导致调亮度时误熄屏 | 并入 AON 注视修复 v2.0 |
| v3.1 | 只能靠 `dumpsys` 猜功率与耗电 | 新增 WebUI 控制台、10s 电源采样、精确唤醒锁/作业统计 |
| v3.2 | WebUI 反复显示「限流 0.2A」，偶尔连续多秒 | 拆出 1s 轻量限流看护，打破与 PowerKeeper 的 10s 相位锁死 |
| v3.3 | 电池 11.28A 充电却显示适配器 1.84W，违反能量守恒 | 判定 `usb/current_now` 为 PPS 软件影子值，按电池功率 ÷0.92 估算并标注「估」 |
| v3.4 | 40–50W 长期满负荷，头与机身发烫 | 三档功率 cool(≈28W，默认) / balanced(≈36W) / full(满速) |
| v3.5 | 想按温度自动降温，但充电头无温度遥测 | 以 Type-C 口/USB/电池温度作代理，42/38/35℃ 三档自动降流 |
| v3.6 | 合盖息屏后仍温热、掉电 | 背光节点轻量探测，各循环按屏态降频（限流 1s→3–10s、采样 10s→30s 去 dumpsys、快照 5→15min、AON 5→20s） |
| v3.7 | 息屏仍有 5 次/秒 `dumpsys`；自家 AON 看护从未启动 | bind mount 替换 ROM 的 rotfx 看护；单实例判断改精确匹配，避免把 ROM 脚本当自己 |
| v3.8 | 息屏 logcat 被 AON 事件刷爆、`logd` 吃 CPU | 息屏暂停 `aon_daemon.bin`，亮屏 5 秒内自动恢复 |
| v3.9 | 模块自己每 10s 全量扫 `/proc`（上千 fork，曾卡死 `tr` 51 秒） | 改 `pgrep -f` 单次匹配，息屏 30s 一轮 |
| v3.10 | 息屏仍有每 5 秒一次的 `cmd` 进程唤醒 | 息屏分支不调 `settings`/`getprop`，gaze 复查改亮屏 60s，init 检查 30s |

## 现在具备的功能

| 分区 | 能力 |
|---|---|
| 亮度/显示 | 四档亮度（boot40 默认 40% / bright / balanced / stock）、开机防黑屏、HDR 52 点曲线、横屏锁定、电池容量校验 |
| 音频 | 杜比全景声三档调音（stock/boost/boost2）、关闭 Dolby HT 崩溃路径（修抖音/B 站无声）、`dap.dex` hook 默认停用 |
| 充电 | 快充识别、1s 限流看护、功率三档、按接口温度自动降档、PPS 影子读数修正、SDP 电脑 USB 不拉高 |
| 待机 | 屏态探测与全链路降频、ROM 看护替换、AON daemon 息屏暂停、`/proc` 扫描改 `pgrep` |
| 控制台 | WebUI（实时功率 / 耗电统计 / 快捷配置）、`action.sh` 全部子命令、7 个日志、4 个只读诊断工具 |

## 安装

1. 在 SukiSU Nova / KernelSU 管理器中刷入 `Y900_HyperOS4_Fix_v3.10_SukiSU_Nova.zip`（安装脚本会校验 `ro.board.platform=sun`，不匹配即中止）。
2. **重启**（`post-fs-data` 阶段要完成 bind mount）。
3. 管理器 → 模块 → 本模块 → **WebUI** 打开控制台；或执行 `sh /data/adb/modules/y900_hyperos4_fix/action.sh` 查看命令列表。

升级直接覆盖安装即可，`brightness.profile` / `charge.profile` / 日志 / 快照都保留。卸载前先跑 `uninstall.sh` 按快照还原亮度、旋转与快充开关。

## 文件与校验值（SHA-256）

| 文件 | 大小 | SHA-256 |
|---|---|---|
| `Y900_HyperOS4_Fix_v3.10_SukiSU_Nova.zip` | 90,203 B | `8d4fad01c335c0438368a18500d68f044a7238229fa833a3f4116b74c252deba` |

## 已知限制

- 66W 头跑不到标称：移植侧没有 MiPPS 私有认证体系，实测 40–60 W，基本跑满这套方案；再往上需硬件/内核/温控三方确认，模块只提供只读探查。
- 充电头温度无法读取（PD/PPS 不回传），只能用本机 Type-C 口温度作代理。
- 息屏时 AON 的「靠近亮屏 / 注视」不生效（本移植 presence 恒报 absent），这是省电取舍，亮屏即恢复。
- `dap.dex` hook 开启会复现 `audioserver` 崩溃，默认停用且不建议开启。

详细功能、根因分析与使用手册见仓库 [README](README.md)。
