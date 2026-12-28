# Y900 13 澎湃 4 移植版 · 综合修复模块

> 一个 SukiSU Nova / KernelSU 模块，把 **联想拯救者 Y900 13（TB522FU）** 刷入 **小米 Pad 8 Pro HyperOS 4.0.6.0（Android 17 / SDK 37）移植版** 之后的一连串「能用但难用」的问题，按根因逐项修掉：开机极暗、重启变竖屏、HDR 滑条半截失效、抖音/B 站无声卡顿、66W 头却只充二十几瓦、合盖待机偷偷耗电。

| 项 | 值 |
|---|---|
| 模块 ID | `y900_hyperos4_fix` |
| 当前版本 | **v3.10**（versionCode 3100） |
| 设备 | Legion Y900 13 / TB522FU / `sun`（SM8750） |
| 原生底包 | ZUXOS 2.5.10.076 |
| 目标 ROM | Xiaomi Pad 8 Pro HyperOS 4.0.6.0（Android 17）移植版 |
| Root | SukiSU Nova / KernelSU（需支持 systemless 与 `resetprop`） |
| 作者 | 7-Shadow |
| 许可 | MIT |

模块只做「运行时修复」：改 `settings`、`sysfs`、`prop`、bind mount，**不碰 bootloader 与固件分区**，卸载后按安装时快照还原。

---

## 1. 先看结论：它到底修了什么

| 现象（你会遇到的） | 根因 | 模块的做法 | 起始版本 |
|---|---|---|---|
| 开机瞬间屏幕几乎全黑，自动亮度在室内把亮度压到 5–30% | 本机 `mScreenBrightnessDefault=0.0747`（7.5%）、`mInitialAutoBrightness=0`，开机时传感器还没出数 | 等 `settings` 服务就绪后锁手动亮度 102/255（≈40%），开机完成再补一次；可切 bright / balanced / stock | v2.5 |
| 重启后变竖屏，要手动转回来 | SettingsProvider 把 `accelerometer_rotation` 复位为 1、`user_rotation` 复位为 0 | 开机尽早锁一次 + 开机完成后重复锁 3 次（`user_rotation=1`） | v2.5 |
| HDR 亮度滑条拉到 50% 后没反应 | 面板 `sdrHdrRatioMap` 只有 2 个点（2.0/8.0、500/1.5） | 按本机 52 个 nits 点重写平滑曲线，bind mount 覆盖 3 份 `displayconfig` | v2.5 |
| 抖音 / B 站无声、卡顿、播放异常 | `libaudioflinger` 里 `setDolbyProfile → EffectDapController::setParam` 空指针，`audioserver` 反复 SIGSEGV | 关掉会踩雷的 Dolby HT 动态场景路径，杜比全景声改由 dax-default.xml 三档调音承担 | v2.5 |
| 66W 头只跑 20 几瓦 | SELinux 拒绝 `system_server` 读 `usb/real_type`，快充开关为空，PowerKeeper 每 10s 把 `input_current_limit` 压回 0.2A | 放行 sysfs + 启用快充开关 + 关游戏慢充 + 1s 限流看护打破 10s 相位锁死 | v2.6 → v3.2 |
| 控制台显示「输入 1.8W / 限流 0.2A」，和电池 50W 对不上 | PPS 下充电 IC 按协商 APDO 自主供电，`usb/current_now` 成了不同步的软件影子值 | 用「电池功率 ÷ 0.92」估算输入功率，原值另存并标注「估算 / 原值未生效」 | v3.3 |
| 充电头和机身烫手 | 没有充电头温度遥测（PD/PPS 不回传） | 以 Type-C 口 / USB / 电池温度作发热代理，三档自动降功率 | v3.5 |
| 合盖息屏后仍然掉电、机器发热 | ROM 自带旋转看护每 0.2s 跑 `dumpsys window`；AON daemon 息屏时每秒写几百行事件刷爆 logcat；模块自己每 10s 全量扫 `/proc` | 屏态探测 + 各看护按亮灭降频 + 息屏暂停 AON daemon + `pgrep` 替代全量扫描 | v3.6 → v3.10 |

实测收益（息屏静置，见 v3.9 / v3.10 验证）：**息屏 CPU 忙时占比 16% → 4.4% → 约 1.9%**，`aon_evt` 从每秒约 700 行降到 0，`logd` 从 16 tick/3s 降到 0。

---

## 2. 安装 / 升级 / 卸载

### 安装

1. 确认设备已 root（SukiSU Nova 或 KernelSU），且 ROM 是「Y900 13 + 澎湃 4 移植版」这套组合。
2. 在管理器里选择 `Y900_HyperOS4_Fix_v3.10_SukiSU_Nova.zip` 安装。安装脚本会校验 `ro.board.platform == sun`，不匹配直接中止，不会写坏别的机器。
3. 安装期会生成一份原始状态快照到 `/data/adb/.y900_h4_fix.state`（亮度、方向、快充开关、`com.miui.analytics` 启用状态），**这份快照是卸载还原的依据**，请勿删除。
4. **重启**。模块在 `post-fs-data` 阶段做 bind mount，在 `service` 阶段启动各看护；不重启只有部分任务生效。

### 升级

直接用新 ZIP 覆盖安装即可就地升级，`charge.profile`、`brightness.profile`、日志与快照都保留，重启后生效。

### 卸载与还原

卸载模块后执行一次 `sh /data/adb/modules/y900_hyperos4_fix/uninstall.sh`（或在卸载前先跑一次），把亮度档、旋转锁定、快充开关按快照改回原值。**bind mount 随模块卸载自动消失**，不会残留覆盖文件。

> 账号页 / 云服务 / 查找设备那一摊已经拆成独立模块 `Y900_AccountCloud_Fix`，本模块不再改动那些包，避免两个模块抢同一批组件。

---

## 3. 功能总览（v3.10 实际生效的部分）

### 3.1 亮度与显示

| 能力 | 参数 | 说明 |
|---|---|---|
| 开机防黑屏 | `screen_brightness=102`（40%）、`mode=0`、`dim_screen=0` | 先等 `settings` 服务可用（最多 60s），`boot_completed` 后再补写一次，防止被开机服务重置 |
| 亮度四档 | `boot40`（默认，手动 40%）/ `bright`（自动 +0.75）/ `balanced`（自动 +0.60）/ `stock`（还原快照） | 记录在 `brightness.profile`，`action.sh` 不带参数即循环切换 |
| HDR 曲线 | `sdrHdrRatioMap` 52 点，0.2289/1.4000 → 782.4283/1.0000 | 只覆盖 `panel_config.xml`；目标文件 sha 不在白名单就跳过，保护第三方改过的调音/曲线 |
| 横屏锁定 | `accelerometer_rotation=0` + `user_rotation=1` | 物理面板 2560×3840、`installOrientation=ROTATION_270`，锁错方向会反着来，所以固定 `user_rotation=1` |
| 电池容量 | 12700mAh RRO | 本机底包已内置同指纹，模块只做校验记录，不重复挂载 |

### 3.2 音频

- **杜比全景声三档调音**：`presets/stock.xml`、`boost.xml`、`boost2.xml`（默认 boost2），bind mount 到 `/vendor/etc/dolby/dax-default.xml`；目标文件 sha 必须在白名单内（本机 stock 与预设同源），否则跳过，避免盖掉别人的调音。
- **Dolby HT 崩溃路径关闭**：`resetprop ro.vendor.audio.adsp.dolbyht false`、`persist.vendor.audio.dolby.dynamic.scenario false`、清空 `persist.vendor.audio.effectimplenter`，并常驻看护防止被服务改回。**这才是抖音 / B 站无声、卡顿的根因**，关闭后杜比全景声设置与 DAP effect 照常可用。
- **`dap.dex` hook 默认停用**：该 hook 会走到 `EffectDapController::setParam` 空指针路径，把 `audioserver` 反复打崩（崩溃循环：effect created → audioserver died → 重建 → 再崩）。要试验可手动 `touch $MODDIR/dap_hook.enable` 后重启（不推荐）。

### 3.3 充电（这块改动最多）

**快充识别链路**

| 环节 | 处理 |
|---|---|
| SELinux | `sepolicy.rule` 放行 `system_server` 读 `usb/real_type`（原本 `avc denied`，导致识别不到快充头） |
| 快充开关 | `settings put secure key_fast_charge_enabled / fast_charger_mode / phone_is_fast_charge = 1` |
| 游戏慢充 | `resetprop persist.sys.game_slow_charge 0` |
| 硬限流 | `qcom-battery/restrict_chg = 0`、`charge_control_en = 0`（可写才写） |
| 反复压制 | 1s 轻量看护只读三个 sysfs，偏离目标就写回，打破「PowerKeeper 每 10s 压到 0.2A、模块每 10s 拉回 5A」的同频锁死 |

**三档功率**（`charge.profile`，默认 `cool`）

| 档位 | 目标输入限流 | 预计功率 | 适用 |
|---|---|---|---|
| `cool`（默认） | 3.0 A | ≈28 W | 头/机身明显降温 |
| `balanced` | 3.8 A | ≈36 W | 速度温度兼顾 |
| `full` | 跟随 `current_max`（5 A） | 40–60 W | 需要快充时 |

> 电脑 USB（`real_type=SDP`）一律不动，保持 500mA 标准安全值；未接快充适配器时看护自动降到 5–10s 一轮。

**温度自动降档**（外部充电头没有温度遥测，用本机接口温度当发热代理）

| 触发条件 | 目标限流 | 说明 |
|---|---|---|
| Type-C 口 ≥42 ℃ 或 USB/电池 ≥42 ℃ | 2.2 A（≈21 W） | `hot` |
| Type-C 口 ≥38 ℃ 或 USB ≥38 ℃ 或电池 ≥40 ℃ | ≤2.8 A（≈27 W） | `warm` |
| Type-C 口 ≥35 ℃ 或 USB ≥35 ℃ | 3.0 A（≈28 W） | 温和降档 |
| 其余 | 按 `charge.profile` | cool / balanced / full |

状态变化写进 `logs/charge.log`，`action.sh power` 会直接显示当前目标电流与 Type-C 口温度。

**PPS 影子读数修正**：充电中若 `usb 电压 × 电流 < 电池功率 × 0.5`，判定 `usb/current_now` 不可信，改用 `电池功率 / 0.92` 估算输入功率与电流，原始值保留在 `USB_RAW_*`、`USB_ILIMIT_RAW_A`，同时输出 `USB_NODE_UNRELIABLE`、`USB_ILIMIT_SHADOW` 标记，WebUI 上标注「估 / 原值 0.20A 未生效」。

**关于「66W 跑不满」**：这套移植没有 MiPPS 私有认证体系（那是小米澎湃 P1/P2 的 `vendor.xiaomi.hardware.micharge`），桥接小米 HAL 在联想 ZUXOS 底包上没有落点；PD/PPS 握手本身是通的，实测已能协商到 10.5V × 5A 档，入电池 40–60 W，基本跑满这套 66W 方案。再往上需要同时确认「头有 11V/6A APDO、内核策略允许抬高 VBUS、充电 IC 与温控允许 6A」，盲写 `voltage_max` 有过压风险，模块**不**做这件事，只提供 `tools/pps_probe.sh` 只读诊断。

### 3.4 待机与合盖息屏

| 项目 | 亮屏 | 息屏 / 合盖 |
|---|---|---|
| `tools/screen_state.sh` | 读背光节点判断亮灭，**不 fork、不调 dumpsys**；读不到时按「亮屏」处理 | 同上 |
| 限流看护（1s 循环） | 1s | 3s（无快充时 5–10s） |
| 电源采样（10s 循环） | 10s，读 sysfs | 30s，已去掉 `dumpsys power` |
| 耗电快照 | 5 min | 15 min |
| AON 巡检 | 5s | 20s；daemon 直接暂停 |
| ROM 旋转看护（`tb522fu_rotfx_watch.sh`） | 1s | 停轮询，零 `dumpsys` |
| ROM AON 看护（`tb522fu_aon_watch.sh`） | 正常解析事件 | 跳过解析、快路径 2s |
| AON supervisor（`bin/aon_watch.sh`） | 5s，`gaze` 复查每 60s | 5s 但**完全不调 `settings`/`getprop`**，`init` 检查降到 30s |
| 杜比 DAP 看护 | 10s | 30s |
| 磁吸电量弹窗（配套手写笔模块） | 正常 | 息屏不弹 |

实测（息屏静置）：CPU 忙时占比 **16% → 4.4% → 约 1.9%**（305 ticks / 20s / 8 核），`settings` 进程 30 秒内 0 次，`aon_evt` 不增长；按亮后 8 秒内 `aon_daemon.bin` 自动恢复，再息屏 8 秒内被杀掉。

### 3.5 控制台、日志与诊断工具

**WebUI 控制台**：管理器 → 模块 → 本模块卡片 → **WebUI（配置）**，页面在 `webroot/index.html`，后端是 `tools/webui_power.sh`（实时功率）与 `tools/webui_drain.sh`（耗电统计）。能看到电池/适配器功率、限流与最大档、充电档位、Type-C 口温度、后台耗电排行与唤醒锁/作业统计，并直接切亮度档、充电档、杜比预设、旋转锁。

**日志**（都在 `$MODDIR/logs/`，超限自动截断）

| 文件 | 内容 |
|---|---|
| `service.log` | 服务主日志 |
| `boot_brightness.log` | 开机亮度锁与二次补写 |
| `rotation.log` | 横屏锁定尝试记录 |
| `charge.log` | 快充初始化、限流看护写回、温控降档、10s 电源采样 |
| `power_history.log` | 10s 电源采样（供 WebUI 算平均功率与趋势） |
| `drain.log` / `drain_baseline.txt` | 后台耗电快照与基线对照 |
| `display_battery.log` | 电池容量、HDR 曲线点数、杜比视界 C2 库校验 |
| `post-fs-data.log` | bind mount 结果与 sha 校验 |
| `aon.log` | AON 看护与 daemon 暂停/恢复 |

**只读诊断**：`tools/verify.sh`（总检）、`tools/verify_aon.sh`、`tools/standby_probe.sh`（合盖前后对比：背光、`mWakefulness`、suspend 成败、deviceidle、唤醒锁、Top CPU）、`tools/pps_probe.sh`（PD/PPS 协商与节点可写性）、`tools/set_preset.sh`（杜比预设）。

---

## 4. 修复时间线（按版本顺序）

### v2.5 — 从澎湃 3 搬到本机底包：六项基础适配

把 Y900 13 澎湃 3 综合修复模块 v3.8 的结论整体移植到 ZUXOS 2.5.10.076 + 澎湃 4 移植版，逐项重新核对指纹后落地：

1. **电池容量 12700mAh RRO** —— 本机已内置同指纹，只做校验，不重复挂载（避免 RRO 叠加）。
2. **HDR 亮度曲线** —— 原曲线只有 2 个点，滑条过 50% 失效；按本机 `screenBrightnessMap` 的 52 个 nits 点重写 `sdrHdrRatioMap`，覆盖 3 份 `displayconfig`（3 份内容一致，逐份挂）。
3. **杜比视界 P7.6 / C2** —— 本机 `c2.dolby.vision.dec.so` 原生支持 profile 7，因此**不套用**澎湃 3 的旧 HEVC 补丁，避免把能力降级。
4. **后台耗电 / 查找设备** —— `com.xiaomi.finddevice` 属 MIUI 核心包，`pm disable` 无效，改 `pm suspend` + `pm uninstall -k --user 0` 按用户卸载并常驻看护（当时实测清掉 8h41m 的 partial wake lock），其余 4 个云/统计包 `disable-user`。（**v2.9 起拆到独立模块**）
5. **开机亮度 + 杜比全景声 + Dolby HT** —— 亮度锁 40%、三档调音、关闭会把 `audioserver` 打崩的 Dolby HT 路径。
6. **开机横屏锁定** —— 修复重启变竖屏。

### v2.6 — 66W 快充恢复

现象：原装 66W 头插上只跑 20 几瓦。根因是四层叠加：SELinux 拒绝读 `usb/real_type` 导致识别不到快充头、PowerKeeper 三个快充开关为空、`persist.sys.game_slow_charge=1` 触发游戏慢充、`restrict_chg` 可能为 1。处置：`sepolicy.rule` 放行 + 打开三个快充开关 + 关游戏慢充 + 解硬限流 + 握手期间防止 `input_current_limit` 被压回 500mA。

### v2.7 / v2.8 — 描述与文档收口

功能不变，把 module.prop 的长描述收敛成可读版本，补齐「一键诊断 + 快照还原」的说明。

### v2.9 — 账号云修复拆成独立模块

账号页 / 云服务 / 查找设备的改动与本模块的显示、充电修复耦合度低，拆成 `Y900_AccountCloud_Fix`，本模块只保留 `com.miui.analytics` 的快照与还原，避免两个模块改同一批组件互相打架。

### v3.0 — 并入 AON 注视修复 v2.0

现象：注视功能下 UID 漂移，调亮度时会被判成「人走」→ 5 秒压暗、10 秒熄屏。处置：完整并入 AON 注视修复（daemon + 看护 + 关掉会误熄屏的 `gaze_lock_screen_setting` 路径）。

### v3.1 — WebUI 控制台与 10s 电源采样

新增 `webroot/index.html` 控制台、`webui_power.sh` / `webui_drain.sh` 两个后端；开始每 10s 记录一行电源采样（时间、容量、`charge_counter`、电池电压/电流、`real_type`、USB 电压/电流、限流、`current_max`、`voltage_max`、亮屏），并补上精确的唤醒锁与作业（job）统计。此前只靠 `dumpsys` 猜，有了采样才能谈「平均功率」和「耗电趋势」。

### v3.2 — 1s 高频限流看护

现象：WebUI 上「输入限流 0.20A」反复出现，偶尔连续多秒停在 0.2A。根因：PowerKeeper 每 10s 压回 200000µA，模块原来也每 10s 拉回 5A，两个 10s 周期相位容易锁死。处置：拆出独立的 1s 轻量看护，只读 `real_type` / `input_current_limit` / `current_max`，不跑 `dumpsys`、不写采样日志，只在不达标时写回，0.2A 窗口从最长 10s 缩到最长 1s。

### v3.3 — PPS 影子读数修正

现象：电池明明 11.28A 充电，适配器输入栏却是 1.84W、限流 0.2A，两组数字违反能量守恒。根因：PPS 模式下充电 IC 按协商 APDO 自主供电，`usb/current_now`、`input_current_limit` 是未同步的软件影子值，不是真实 VBUS 电流。处置：加一致性判断（`usb 功率 < 电池功率 × 0.5` 即判不可信），改用电池功率 / 0.92 估算，原始值另存，页面标注「估 / 原值未生效」，避免自己误导自己。

### v3.4 — 充电功率三档

现象：40–50W 长期运行，充电头满负荷发烫。处置：新增 `cool`（3A≈28W，默认）/ `balanced`（3.8A≈36W）/ `full`（跟随 `current_max`）三档，1s 与 10s 两个看护都按档位写节点，SDP 电脑 USB 保持 500mA 不动；`action.sh charge` 与 WebUI 按钮都能切。

### v3.5 — 温度自动降档

现象：想按「头烫」自动降功率，但 PD/PPS 不提供充电器温度遥测，平板只能读自己这侧。处置：以 `thermal_zone71`（Type-C 口）、`usb1-conn-therm`、`battery/temp` 作发热代理，42/38/35 ℃ 三档自动压到 2.2A / 2.8A / 3.0A；10s 循环算好有效目标写进 `charge.target`，1s 看护只读这个文件，手动档位与温控不再互相打架。

### v3.6 — 合盖 / 息屏待机优化（第一轮）

现象：合盖息屏后机器仍温热、掉电快。处置：新增轻量背光探测 `screen_state.sh`（读背光节点，不 fork、不调 `dumpsys`，判不出就当亮屏），各循环按屏态降频：限流看护 1s→3–10s、电源采样 10s→30s 且去掉 `dumpsys power`、耗电快照 5→15 分钟、AON 巡检 5→20s；亮屏自动恢复原频率。

### v3.7 — 替换 ROM 自带看护 + 修单实例误判

现象 A：息屏 CPU 仍有明显占用，`dumpsys` 5 次/秒。根因：ROM 自带 `system_ext/bin/tb522fu_rotfx_watch.sh` 每 0.2s 跑一次 `dumpsys window`，息屏也不停。处置：`post-fs-data.sh` 用 bind mount 把它换成息屏静默版（息屏零 `dumpsys`、亮屏 1s 一次，音量路由逻辑不动）。
现象 B：自家 AON supervisor 从未启动。根因：单实例判断用名字模糊匹配，把 ROM 的 `tb522fu_aon_watch.sh` 当成了自己。处置：改用精确匹配（`bin/aon_watch\.sh`）。

### v3.8 — 息屏暂停 AON daemon

现象：息屏时 logcat 被刷爆，`logd` 持续吃 CPU。根因：本移植里 AON 的 presence 恒报 absent，daemon 却仍按约 700 行/秒写 `aon_evt`，`cameraserver` 每个事件打 5 行。处置：息屏时由 supervisor 杀掉 daemon，亮屏 5 秒内自动拉起；`sys_aon_watch.sh` 息屏跳过事件解析。

### v3.9 — 去掉每 10s 全量 `/proc` 扫描

现象：模块自己成了耗电源。根因：任务 C 每 10s 遍历 800+ 进程做 `tr | grep`，每次上千 fork，实测有一次 `tr '\0'` 卡在一个核上 100% 跑了 51 秒。处置：改 `pgrep -f` 单次匹配，息屏 30s 一轮。

### v3.10 — 息屏 supervisor 不再调 settings

现象：息屏后仍有周期性 `cmd` 进程唤醒，开机早期还会刷 `aon.log` 报错。根因：`aon_watch.sh` 不管亮灭每 5 秒调一次 `settings get secure gaze_lock_screen_setting`（每次一个 `cmd` 进程），失败时还改调 `settings put`。处置：息屏分支完全不调 `settings`；`gaze` 复查只在亮屏每约 60 秒一次并对失败容错；`init` 守护检查息屏后降到 30 秒。另外清理了设备上误建的异常模块目录 `/data/adb/modules/y900_hyperos4_fix\r`（目录名带回车符，部署脚本也加了兜底清理）。

---

## 5. 目录结构

```
module/                     ← 模块负载（与 Release 里的 zip 逐字节同源）
├── module.prop             ← 模块信息与完整变更说明
├── customize.sh            ← 安装期平台校验 + 原始状态快照
├── post-fs-data.sh         ← 早期 bind mount（杜比 dax / HDR 曲线 / ROM 看护替换）
├── service.sh              ← 开机后期五项任务 + 充电/温控/电源采样看护
├── uninstall.sh            ← 按快照还原亮度、旋转、快充开关
├── action.sh               ← 管理器「执行」入口与所有子命令
├── sepolicy.rule           ← charging sysfs 放行
├── brightness.profile      ← 当前亮度档
├── charge.profile          ← 当前充电档（cool / balanced / full）
├── dap.dex                 ← 杜比 hook 辅助程序（默认不启动）
├── bin/                    ← AON supervisor 与 ROM 看护替代脚本
├── tools/                  ← WebUI 后端、屏态探测、诊断与预设切换
├── files/                  ← dax-default.xml、panel_config.xml
├── presets/                ← 杜比三档调音预设
├── webroot/index.html      ← WebUI 控制台
└── logs/drain_baseline.txt ← 耗电基线对照
build/
├── build_zip.py            ← 按 module.prop 版本号打包（含断言与 testzip）
└── deploy_v310.sh          ← 推送设备 → 部署 → 重启服务的参考脚本
```

## 6. 已知限制与取舍

- **66W 头跑不到标称 66W**：受移植侧缺少 MiPPS 私有认证体系限制，实测 40–60 W；再往上需要硬件/内核/温控三方同时确认，模块只提供只读探查，不做冒险写值。
- **拿不到充电头温度**：PD/PPS 协议不回传充电器温度，只能以本机接口温度作代理；「头烫」的判断依据是功率与接口温度，不是头本身的读数。
- **息屏时 AON 的「靠近亮屏 / 注视」不生效**：本移植 presence 恒报 absent，这两项本来就不工作，息屏暂停 daemon 更省电；若想保留，可改成「仅合盖时暂停」。
- **ERP / 第三方调音保护**：dax 与面板曲线只在目标文件 sha 属于白名单时挂载，装过别家调音的机器不会被覆盖。
- **`dap.dex` hook 不可开启**：开了会复现 `audioserver` 崩溃循环，属于已知不可用路径。

## 7. 构建与发布

```bash
python build/build_zip.py          # 读 module/module.prop 的版本号，输出 dist/Y900_HyperOS4_Fix_v3.10_SukiSU_Nova.zip
```

脚本会做：文本文件 LF 归一化、按 KernelSU 规范设置 0755/0644 权限、`testzip()` 校验、关键断言（`charge_target()`、`thermal_zone71`、`tools/screen_state.sh`、`bin/sys_*_watch.sh`、AON 息屏分支不得出现 `settings`/`getprop`、任务 C 不得残留 `/proc` 全量扫描）。断言不过直接抛错，防止打包出「看起来对、其实退回旧逻辑」的包。

## 8. 校验值

```
Y900_HyperOS4_Fix_v3.10_SukiSU_Nova.zip   8d4fad01c335c0438368a18500d68f044a7238229fa833a3f4116b74c252deba
```

## 9. 许可

MIT，作者 7-Shadow。模块内的脚本、WebUI 与调音预设可自由修改再分发；因涉及 root 与充电链路，二次修改请自行承担风险，尤其不要盲目抬高 `voltage_max` / `current_max`。
