#!/system/bin/sh
# service.sh — 五项完整适配的开机后期服务
#   A 后台耗电/查找设备禁用    B 自动亮度与亮屏优化
#   C 杜比全景声 DAP 守护      D 电池/HDR/杜比视界 C2 状态诊断
# 兼容 KernelSU / SukiSU Nova。pm/am/settings/cmd 输出先捕获再打印，
# 避免 binder 调用继承指向 /data 日志的 fd 触发 SELinux 拒绝（translate fd failed）。
MODDIR=${0%/*}
mkdir -p "$MODDIR/logs"
SLOG="$MODDIR/logs/service.log"
[ -f "$SLOG" ] && [ "$(wc -c < "$SLOG" 2>/dev/null || echo 0)" -gt 131072 ] && \
  tail -n 150 "$SLOG" > "$SLOG.tmp" && mv -f "$SLOG.tmp" "$SLOG"

rotate_log() {
  local f="$1"
  [ -f "$f" ] && [ "$(wc -c < "$f" 2>/dev/null || echo 0)" -gt 262144 ] && \
    tail -n 200 "$f" > "$f.tmp" && mv -f "$f.tmp" "$f"
}
# 轻量屏态探测（无 fork/dumpsys）：息屏/合盖后各看护循环降频，亮屏自动恢复
if [ -r "$MODDIR/tools/screen_state.sh" ]; then . "$MODDIR/tools/screen_state.sh"; else screen_on(){ return 0; }; fi

# ---------- 任务 A：已拆分至独立模块 Y900_AccountCloud_Fix（账号页/云服务/查找设备） ----------# ---------- 任务 B：开机亮度锁定 40% + 防黑屏（settings 层，可还原） ----------
# 根因：本机 mScreenBrightnessDefault=0.0747(7.5%)、mInitialAutoBrightness=0，
#   开机瞬间光传感器未出数 -> 几乎全黑；且 v2.4 早期 settings 调用时
#   SettingsProvider 尚未就绪（Can't find service: settings）导致保底亮度从未生效，
#   之后自动亮度在室内把亮度压到 5~30%（用户反馈开机太暗）。
# 修复：等待 settings 服务就绪后尽早锁手动亮度 102/255 (~40%)、mode=0、dim_screen=0；
#   boot_completed 后再补一次防止 SettingsProvider 重置。默认 boot40 档保持 40%，
#   仍可通过 action.sh 切回 bright/balanced/stock 自动亮度档。
(
  BLOG="$MODDIR/logs/boot_brightness.log"
  rotate_log "$BLOG"
  STATE="/data/adb/.y900_h4_fix.state"
  PROFILE=$(cat "$MODDIR/brightness.profile" 2>/dev/null | tr -d ' \r\n')
  [ -n "$PROFILE" ] || PROFILE="boot40"
  BOOT_LUX=102   # 102/255 = 40.0%

  # 等待 settings 服务可用（service.sh 早期 system_server 尚未起来）
  w=0
  while [ "$w" -lt 60 ]; do
    CHK=$(settings get system screen_brightness 2>/dev/null)
    case "$CHK" in
      ''|*[!0-9]*) sleep 1; w=$((w + 1)) ;;
      *) break ;;
    esac
  done

  apply_boot_floor() {
    {
      echo "=== boot_brightness floor $(date '+%F %T') profile=$PROFILE waited=${w}s ==="
      out=$(settings put system screen_brightness_mode 0 2>&1); [ -n "$out" ] && printf '%s\n' "$out"
      out=$(settings put system screen_brightness "$BOOT_LUX" 2>&1); [ -n "$out" ] && printf '%s\n' "$out"
      out=$(settings put system dim_screen 0 2>&1); [ -n "$out" ] && printf '%s\n' "$out"
      echo "  floor applied: mode=$(settings get system screen_brightness_mode 2>/dev/null) brightness=$(settings get system screen_brightness 2>/dev/null) (~40%)"
    } >> "$BLOG" 2>&1
  }
  apply_boot_floor

  # 阶段 2：等 boot_completed + 传感器稳定，防止开机服务重置亮度
  while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 1; done
  sleep 6
  {
    echo "=== brightness_tune $(date '+%F %T') profile=$PROFILE ==="
    case "$PROFILE" in
      boot40)
        # 默认：保持开机 40% 手动亮度，避免自动亮度在室内压暗
        apply_boot_floor
        ;;
      bright)
        out=$(settings put system screen_auto_brightness_adj 0.75 2>&1); [ -n "$out" ] && printf '%s\n' "$out"
        out=$(settings put system screen_brightness_mode 1 2>&1); [ -n "$out" ] && printf '%s\n' "$out"
        out=$(settings put system dim_screen 0 2>&1); [ -n "$out" ] && printf '%s\n' "$out"
        ;;
      balanced)
        out=$(settings put system screen_auto_brightness_adj 0.60 2>&1); [ -n "$out" ] && printf '%s\n' "$out"
        out=$(settings put system screen_brightness_mode 1 2>&1); [ -n "$out" ] && printf '%s\n' "$out"
        out=$(settings put system dim_screen 0 2>&1); [ -n "$out" ] && printf '%s\n' "$out"
        ;;
      stock)
        # 不改动自动亮度，但保留开机保底阶段已设值由 action.sh/uninstall.sh 还原
        echo "  stock: keep floor brightness only" ;;
      *) echo "  unknown profile '$PROFILE', skip" ;;
    esac
    echo "  screen_brightness_mode=$(settings get system screen_brightness_mode 2>/dev/null)"
    echo "  screen_brightness=$(settings get system screen_brightness 2>/dev/null)"
    echo "  screen_auto_brightness_adj=$(settings get system screen_auto_brightness_adj 2>/dev/null)"
    echo "  dim_screen=$(settings get system dim_screen 2>/dev/null)"
  } >> "$BLOG" 2>&1
) &

# ---------- 任务 C：杜比全景声 DAP hook 守护（默认禁用，防 audioserver 崩溃） ----------
# 根因（2026-12-27 实测）：本机澎湃OS4 的 libaudioflinger.so 中
#   AudioFlinger::setDolbyProfile -> EffectDapController::setParam 存在空指针解引用，
#   v3.8 的 dap.dex(com.y900.dolbyhook.Main) 反射调用 enable 会触发该路径，
#   导致 audioserver 反复 SIGSEGV(0x18) 崩溃 -> 抖音/B站等 App 无声、卡顿、播放异常。
#   崩溃循环：effect created -> audioserver died -> death_hook 重建 -> 再崩。
# 处理：默认不启动该 hook，并清理任何残留实例；杜比全景声调音仍由
#   post-fs-data.sh 的 dax-default.xml(boost2) bind mount + 系统原生
#   com.dolby.daxservice / dms-hal / c2-default-service-dax 提供，设置里切音效即可生效。
# 如需强制尝试 hook（不推荐，会复现崩溃），可手动创建 $MODDIR/dap_hook.enable 后重启。
(
  DLOG="$MODDIR/logs/dap-daemon.log"
  rotate_log "$DLOG"
  w=0
  while [ $w -lt 30 ]; do
    AS=$(getprop init.svc.audioserver 2>/dev/null)
    if [ "$AS" = "running" ]; then break; fi
    sleep 1; w=$((w + 1))
  done
  sleep 3
  kill_hook() {
    local hp
    for hp in $(pgrep -f 'app_process.*com\.y900\.dolbyhook\.Main' 2>/dev/null); do
      kill -9 "$hp" 2>/dev/null
    done
  }
  kill_hook
  # 兜底关闭 Dolby HT 崩溃路径（post-fs-data 已设，防止开机后期被服务改回）
  guard_dolby_ht() {
    [ "$(getprop ro.vendor.audio.adsp.dolbyht 2>/dev/null)" = "false" ] || \
      resetprop -p ro.vendor.audio.adsp.dolbyht false 2>/dev/null
    [ "$(getprop persist.vendor.audio.dolby.dynamic.scenario 2>/dev/null)" = "false" ] || \
      resetprop persist.vendor.audio.dolby.dynamic.scenario false 2>/dev/null
    [ -z "$(getprop persist.vendor.audio.effectimplenter 2>/dev/null)" ] || \
      resetprop persist.vendor.audio.effectimplenter "" 2>/dev/null
  }
  guard_dolby_ht
  if [ -f "$MODDIR/dap_hook.enable" ]; then
    DEX="$MODDIR/dap.dex"
    if [ -f "$DEX" ]; then
      echo "=== DAP hook OPT-IN start $(date '+%F %T') (已知可致 audioserver 崩溃) ===" >> "$DLOG"
      if command -v setsid >/dev/null 2>&1; then
        setsid env CLASSPATH="$DEX" app_process /system/bin com.y900.dolbyhook.Main </dev/null >>"$DLOG" 2>&1 &
      else
        nohup env CLASSPATH="$DEX" app_process /system/bin com.y900.dolbyhook.Main </dev/null >>"$DLOG" 2>&1 &
      fi
    fi
  else
    echo "=== DAP hook DISABLED $(date '+%F %T') (avoid EffectDapController::setParam SIGSEGV; native Dolby active) ===" >> "$DLOG"
  fi
  # 常驻轻量看护：仅当未 opt-in 时，确保没有残留 hook 进程反复拉崩 audioserver，
  # 并维持 Dolby HT 关闭状态，杜绝 setDolbyHtEnable 空指针崩溃
  if [ ! -f "$MODDIR/dap_hook.enable" ]; then
    while true; do
      kill_hook
      guard_dolby_ht
      if screen_on; then sleep 10; else sleep 30; fi
    done
  fi
) &

# ---------- 任务 D：电池 12700mAh / HDR 面板 / 杜比视界 C2 状态诊断 ----------
(
  DLOG="$MODDIR/logs/display_battery.log"
  rotate_log "$DLOG"
  i=0
  while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt 90 ]; do sleep 3; i=$((i + 1)); done
  {
    echo "=== display_battery $(date '+%F %T') waited=${i}x3s ==="
    out=$(dumpsys batterystats 2>&1)
    printf '%s\n' "$out" | grep -im1 'Estimated battery capacity'
    for P in /vendor/etc/displayconfig/display_id_4630947039571902850.xml \
             /vendor/etc/displayconfig/display_id_4630947039571902851.xml \
             /vendor/etc/displayconfig/display_id_4630947075271898515.xml; do
      [ -f "$P" ] || continue
      N=$(grep -c '<sdrNits>' "$P" 2>/dev/null)
      echo "  $(basename "$P"): sdrHdrRatioMap_points=$N"
    done
    for L in /vendor/lib64/c2.dolby.vision.dec.so /vendor/lib64/c2.dolby.vision.sec.dec.so \
             /vendor/lib64/libdolbydecoderprocessor.so; do
      [ -f "$L" ] && echo "  $(basename "$L"): exists $(wc -c < "$L" | tr -d ' ')B"
    done
    DAX=/vendor/etc/dolby/dax-default.xml
    echo "  dax-default.xml sha=$(sha256sum "$DAX" 2>/dev/null | awk '{print $1}')"
  } >> "$DLOG" 2>&1
) &

# ---------- 任务 E：开机锁定横屏（修复重启后变竖屏） ----------
# 本机物理面板 2560x3840，installOrientation=ROTATION_270，横屏 = user_rotation 1 + 关闭自动旋转。
# 重启后 SettingsProvider 会把 accelerometer_rotation 复位为 1、user_rotation 复位为 0
# 导致竖屏；boot_completed 后多点重复锁定，防止被开机服务二次重置。
(
  RLOG="$MODDIR/logs/rotation.log"
  rotate_log "$RLOG"
  # 尽早先锁一次（SettingsProvider 在 service 阶段通常已就绪），减少开机竖屏闪烁
  settings put system accelerometer_rotation 0 >/dev/null 2>&1
  settings put system user_rotation 1 >/dev/null 2>&1
  while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 1; done
  {
    echo "=== rotation_lock $(date '+%F %T') ==="
    for attempt in 1 2 3; do
      out=$(settings put system accelerometer_rotation 0 2>&1); [ -n "$out" ] && printf '%s\n' "$out"
      out=$(settings put system user_rotation 1 2>&1); [ -n "$out" ] && printf '%s\n' "$out"
      echo "  attempt=$attempt accel=$(settings get system accelerometer_rotation 2>/dev/null) user=$(settings get system user_rotation 2>/dev/null)"
      [ "$attempt" -lt 3 ] && sleep 3
    done
    echo "  display=$(dumpsys window 2>/dev/null | grep -m1 'Display{#0 state=ON size=')"
  } >> "$RLOG" 2>&1
) &

# ---------- 任务 F：66W 快充恢复（修复移植后 66W 只跑 20W） ----------
# 根因（2026-12-28 实测）：
#   1) ZUXOS 底包把 /sys/class/power_supply/usb|battery 标为 vendor_sysfs_*_supply，
#      移植过来的小米 system_server/PowerKeeper 读 usb/real_type 被 SELinux 拒绝
#      (avc denied read real_type)，无法识别快充适配器 -> sepolicy.rule 放行；
#   2) PowerKeeper 的快充开关 key_fast_charge_enabled / fast_charger_mode /
#      phone_is_fast_charge 在本机为空，默认未启用快充策略；
#   3) persist.sys.game_slow_charge=1 会触发游戏慢充限流；
#   4) qcom-battery 的 restrict_chg / charge_control_en 若被置 1 会硬性限流。
# 处理：启用快充开关、关游戏慢充、解除软件限流；检测到非 SDP 快充适配器时
#   防止 input_current_limit 被框架压回 500mA（SDP 电脑 USB 不强行拉高，保证安全）。
(
  CLOG="$MODDIR/logs/charge.log"
  HIST="$MODDIR/logs/power_history.log"
  rotate_log "$CLOG"
  while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 1; done
  sleep 4
  {
    echo "=== charge66w init $(date '+%F %T') ==="
    for k in key_fast_charge_enabled fast_charger_mode phone_is_fast_charge; do
      out=$(settings put secure "$k" 1 2>&1); [ -n "$out" ] && printf '%s\n' "$out"
    done
    out=$(resetprop -p persist.sys.game_slow_charge 0 2>&1); [ -n "$out" ] && printf '%s\n' "$out"
    [ -w /sys/class/qcom-battery/restrict_chg ] && echo 0 > /sys/class/qcom-battery/restrict_chg 2>/dev/null
    [ -w /sys/class/qcom-battery/charge_control_en ] && echo 0 > /sys/class/qcom-battery/charge_control_en 2>/dev/null
    echo "  game_slow_charge=$(getprop persist.sys.game_slow_charge)"
    echo "  real_type=$(cat /sys/class/power_supply/usb/real_type 2>/dev/null)"
  } >> "$CLOG" 2>&1
  # 充电功率档（charge.profile，可经 action.sh charge cool|balanced|full 或 WebUI 切换）：
  #   cool      ≈3A/28W 输入，降低充电头/机身发热（默认）
  #   balanced  ≈3.8A/36W 输入，兼顾速度与温度
  #   full      跟随 current_max(5A) 满速快充
  # 高频限流看护（每 1s）：移植侧 PowerKeeper 会周期把 input_current_limit 压回
  # 200000uA(0.2A)，1s 轻量循环只读 sysfs、仅在偏离目标档时写节点，打破相位锁定。
  # SDP 电脑 USB 不改动，保证 500mA 标准安全值。
  CP="$MODDIR/charge.profile"
  CT="$MODDIR/charge.target"
  charge_target() {
    local p
    p=$(cat "$CP" 2>/dev/null | tr -d ' \r\n')
    [ -n "$p" ] || p=cool
    case "$p" in
      cool) echo 3000000 ;;
      balanced) echo 3800000 ;;
      full) echo 0 ;;
      *) echo 3000000 ;;
    esac
  }
  # 1s 看护只读取 10s 循环算好的有效目标（含温控降档），避免两处逻辑打架
  # 未接快充适配器（SDP/未知/离线，合盖待机常见）时降频到 5~10s，减少待机唤醒
  (
    while true; do
      RT=$(cat /sys/class/power_supply/usb/real_type 2>/dev/null)
      case "$RT" in
        SDP|""|Unknown)
          ONLINE=$(cat /sys/class/power_supply/usb/online 2>/dev/null)
          if [ "$ONLINE" = "0" ]; then sleep 10; else sleep 5; fi
          continue ;;
      esac
      IL=$(cat /sys/class/power_supply/usb/input_current_limit 2>/dev/null)
      CM=$(cat /sys/class/power_supply/usb/current_max 2>/dev/null)
      T=$(cat "$CT" 2>/dev/null | tr -d ' \r\n')
      case "$T" in ''|*[!0-9]*) T=$(charge_target) ;; esac
      [ "$T" = "0" ] && T="$CM"
      if [ -z "$T" ]; then sleep 1; continue; fi
      if [ -n "$CM" ] && [ "$T" -gt "$CM" ]; then T="$CM"; fi
      if [ -n "$IL" ] && [ "$IL" -ne "$T" ]; then
        echo "$T" > /sys/class/power_supply/usb/input_current_limit 2>/dev/null
        echo "[$(date '+%F %T')] ilimit guard(1s) profile=$(cat "$CP" 2>/dev/null) real_type=$RT: $IL -> $T (cmax=$CM)" >> "$CLOG" 2>&1
      fi
      if screen_on; then sleep 1; else sleep 3; fi
    done
  ) &

  LAST_RT=""
  LAST_TH=""
  LAST_T=""
  SNAP=0
  while true; do
    RT=$(cat /sys/class/power_supply/usb/real_type 2>/dev/null)
    IL=$(cat /sys/class/power_supply/usb/input_current_limit 2>/dev/null)
    CM=$(cat /sys/class/power_supply/usb/current_max 2>/dev/null)
    VN=$(cat /sys/class/power_supply/usb/voltage_now 2>/dev/null)
    CN=$(cat /sys/class/power_supply/usb/current_now 2>/dev/null)
    BCN=$(cat /sys/class/power_supply/battery/current_now 2>/dev/null)
    # 每 10s 记录一行电源采样，供 WebUI / webui_drain.sh 计算耗电趋势与平均功率
    # 字段: ts,capacity,charge_counter_uah,vbat_uv,ibat_ua,real_type,vusb_uv,iusb_ua,ilimit_ua,cmax_ua,vmax_uv,screen_on
    BCAP=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null | tr -d ' \r\n')
    BCHG=$(cat /sys/class/power_supply/battery/charge_counter 2>/dev/null | tr -d ' \r\n')
    BVOLT=$(cat /sys/class/power_supply/battery/voltage_now 2>/dev/null | tr -d ' \r\n')
    BSTAT=$(cat /sys/class/power_supply/battery/status 2>/dev/null | tr -d ' \r\n')
    # 统一电池电流符号：充电为正（流入电池），放电为负
    case "$BSTAT" in
      Charging|Full)
        case "$BCN" in -*) BCN=${BCN#-} ;; esac ;;
      Discharging)
        case "$BCN" in ''|-*) : ;; *) BCN="-$BCN" ;; esac ;;
    esac
    VMAX=$(cat /sys/class/power_supply/usb/voltage_max 2>/dev/null | tr -d ' \r\n')
    # 用背光节点判断亮灭屏（原先每 10s 调一次 dumpsys power，息屏待机时也会唤醒 binder）
    if screen_on; then SCN=1; else SCN=0; fi
    echo "$(date +%s),${BCAP:-0},${BCHG:-0},${BVOLT:-0},${BCN:-0},${RT:-Unknown},${VN:-0},${CN:-0},${IL:-0},${CM:-0},${VMAX:-0},${SCN}" >> "$HIST" 2>/dev/null
    [ "$(wc -c < "$HIST" 2>/dev/null || echo 0)" -gt 262144 ] && \
      tail -n 2000 "$HIST" > "$HIST.tmp" 2>/dev/null && mv -f "$HIST.tmp" "$HIST" 2>/dev/null
    # 适配器类型变化时记录握手快照，便于后续核对 66W 是否真正协商成功
    if [ "$RT" != "$LAST_RT" ]; then
      { echo "[$(date '+%F %T')] adapter real_type=${RT:-none} vusb=${VN:-?}uV iusb=${CN:-?}uA ibatt=${BCN:-?}uA vmax=$(cat /sys/class/power_supply/usb/voltage_max 2>/dev/null) imax=${CM:-?} ilimit=${IL:-?}"; } >> "$CLOG" 2>&1
      LAST_RT="$RT"
      SNAP=0
    fi
    # 快充期间每 30s 记录一次持续功率，用于区分握手能力与实际输入功率
    case "$RT" in
      SDP|""|Unknown) : ;;
      *) SNAP=$((SNAP + 1)); [ "$SNAP" -ge 3 ] && \
          { echo "[$(date '+%F %T')] power real_type=$RT vusb=${VN:-?}uV iusb=${CN:-?}uA ibatt=${BCN:-?}uA ilimit=${IL:-?} vmax=$(cat /sys/class/power_supply/usb/voltage_max 2>/dev/null) imax=${CM:-?}"; } >> "$CLOG" 2>&1 && SNAP=0 ;;
    esac
    # 有效充电目标：用户档位 + 平板侧温度自动降档（Type-C 口/USB 口/电池）
    # 外部充电头无 PD 温度遥测，故以平板接口与电池温度作为发热代理信号。
    T=$(charge_target)
    [ "$T" = "0" ] && T="$CM"
    case "$T" in ''|*[!0-9]*) T=3000000 ;; esac
    if [ -n "$CM" ] && [ "$T" -gt "$CM" ]; then T="$CM"; fi
    PORT_T=$(cat /sys/class/thermal/thermal_zone71/temp 2>/dev/null)
    USB_T=$(cat /sys/class/power_supply/usb/temp 2>/dev/null)
    BATT_T=$(cat /sys/class/power_supply/battery/temp 2>/dev/null)
    case "$PORT_T" in ''|*[!0-9]*) PORT_T=0 ;; esac
    case "$USB_T" in ''|*[!0-9]-*) USB_T=0 ;; esac
    case "$BATT_T" in ''|*[!0-9]-*) BATT_T=0 ;; esac
    USB_T=$((USB_T * 100))
    BATT_T=$((BATT_T * 100))
    TH="normal"
    if [ "$PORT_T" -ge 42000 ] || [ "$USB_T" -ge 4200 ] || [ "$BATT_T" -ge 4200 ]; then
      TH="hot"; T=2200000
    elif [ "$PORT_T" -ge 38000 ] || [ "$USB_T" -ge 3800 ] || [ "$BATT_T" -ge 4000 ]; then
      TH="warm"; [ "$T" -gt 2800000 ] && T=2800000
    elif [ "$PORT_T" -ge 35000 ] || [ "$USB_T" -ge 3500 ]; then
      TH="mild"; [ "$T" -gt 3000000 ] && T=3000000
    fi
    if [ -n "$CM" ] && [ "$T" -gt "$CM" ]; then T="$CM"; fi
    echo "$T" > "$CT" 2>/dev/null
    if [ "$TH" != "$LAST_TH" ] || [ "$T" != "$LAST_T" ]; then
      { echo "[$(date '+%F %T')] charge target profile=$(cat "$CP" 2>/dev/null) thermal=$TH to=$T uA (port=${PORT_T}mC usb=${USB_T}mC batt=${BATT_T}mC cmax=$CM)"; } >> "$CLOG" 2>&1
      LAST_TH="$TH"; LAST_T="$T"
    fi
    [ "$(cat /sys/class/qcom-battery/restrict_chg 2>/dev/null)" = "1" ] && \
      echo 0 > /sys/class/qcom-battery/restrict_chg 2>/dev/null
    # 息屏/合盖后降频到 30s 采样，亮屏保持 10s
    if screen_on; then sleep 10; else sleep 30; fi
  done
) &

# ---------- 任务 G：后台耗电记录（每 5 分钟落盘 logs/drain.log，可随时查看） ----------
(
  DRAIN="$MODDIR/tools/drain_log.sh"
  while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 5; done
  sleep 10
  sh "$DRAIN"
  while true; do
    # 亮屏 5 分钟一次；息屏/合盖后 15 分钟一次，避免频繁触发 dumpsys 打断待机深睡
    if screen_on; then sleep 300; else sleep 900; fi
    sh "$DRAIN"
  done
) &

# ---------- 任务 H：AON 注视功能修复（完整并入 TB522FU 注视功能修复模块 v2.0） ----------
# 根因：AON App UID 漂移（rc 硬编码 10211，实际 10212）导致 init rc daemon 崩溃循环；
#   且 gaze_lock_screen_setting=1 时误判人离开，5 秒压暗至 4%、10 秒强制熄屏。
# 处理：以 root 在 aon_daemon 域运行 aon_daemon.bin 并修复 IPC 权限；
#   保持 init rc 服务停止、gaze_lock_screen_setting=0；单实例看护每 5 秒巡检。
(
  export PATH=/system/bin:/system/xbin:/vendor/bin:/odm/bin:/product/bin
  i=0
  while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt 120 ]; do
    sleep 1; i=$((i + 1))
  done
  . "$MODDIR/bin/aon_common.sh"
  i=0
  while [ ! -d "$DIR" ] && [ "$i" -lt 90 ]; do
    sleep 1; i=$((i + 1))
  done
  snapshot_settings
  disable_gaze_lock
  fix_ipc
  start_root_daemon
  # 单实例保护：若独立注视模块看护已在运行则不重复启动
  WATCHER_RUNNING=false
  if pgrep -f 'bin/aon_watch\.sh' >/dev/null 2>&1; then
    WATCHER_RUNNING=true
  fi
  if [ "$WATCHER_RUNNING" = "false" ]; then
    wpid=$(cat "$MODDIR/aon_watch.pid" 2>/dev/null)
    if [ -z "$wpid" ] || ! kill -0 "$wpid" 2>/dev/null || \
       ! grep -q 'aon_watch.sh' "/proc/$wpid/cmdline" 2>/dev/null; then
      chmod 755 "$MODDIR/bin/aon_watch.sh" 2>/dev/null || true
      setsid sh "$MODDIR/bin/aon_watch.sh" </dev/null >/dev/null 2>&1 &
      echo $! > "$MODDIR/aon_watch.pid"
    fi
  fi
) </dev/null >>"$MODDIR/logs/aon.log" 2>&1 &

exit 0
