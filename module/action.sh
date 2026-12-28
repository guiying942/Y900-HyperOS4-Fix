#!/system/bin/sh
# action.sh — 管理器点「执行」：默认循环切换亮度档位；支持参数
#   sh action.sh                  循环 boot40 -> bright -> balanced -> stock 并即时应用
#   sh action.sh boot40|bright|balanced|stock  应用指定亮度档
#   sh action.sh restore          按快照还原后台包/查找设备组件 + 亮度 + 方向设置
#   sh action.sh preset stock|boost|boost2  切换杜比全景声调音预设
#   sh action.sh rotation lock|auto  锁定横屏 / 恢复自动旋转
#   sh action.sh drain              立即记录一次后台耗电快照到 logs/drain.log
#   sh action.sh power              打印当前实时充电功率（电池/适配器）
#   sh action.sh charge cool|balanced|full|status  切换充电功率档（降温/均衡/满速）
#   sh action.sh clearlog           清空耗电/功率/充电日志（保留基线文档）
#   sh action.sh webui              提示 root 管理器 WebUI 配置界面入口
#   sh action.sh gaze-off|gaze-on|restart  AON 注视：关闭/开启人走锁屏、重启守护
MODDIR=${0%/*}
PROFILE_FILE="$MODDIR/brightness.profile"
STATE="/data/adb/.y900_h4_fix.state"

apply_profile() {
  P="$1"
  case "$P" in
    boot40)
      settings put system screen_brightness_mode 0
      settings put system screen_brightness 102
      settings put system dim_screen 0
      echo "$P" > "$PROFILE_FILE"
      echo "▶ 已应用 [boot40 开机40%手动亮度]: mode=0 brightness=102/255 (~40%) dim_screen=0"
      ;;
    bright)
      settings put system screen_brightness_mode 1
      settings put system screen_auto_brightness_adj 0.75
      settings put system dim_screen 0
      echo "$P" > "$PROFILE_FILE"
      echo "▶ 已应用 [bright 明亮档]: mode=1 adj=0.75 dim_screen=0"
      ;;
    balanced)
      settings put system screen_brightness_mode 1
      settings put system screen_auto_brightness_adj 0.60
      settings put system dim_screen 0
      echo "$P" > "$PROFILE_FILE"
      echo "▶ 已应用 [balanced 均衡档]: mode=1 adj=0.60 dim_screen=0"
      ;;
    stock)
      echo "stock" > "$PROFILE_FILE"
      if [ -f "$STATE" ]; then
        M=$(grep -m1 '^set:screen_brightness_mode=' "$STATE" | cut -d= -f2-)
        B=$(grep -m1 '^set:screen_brightness=' "$STATE" | cut -d= -f2-)
        A=$(grep -m1 '^set:screen_auto_brightness_adj=' "$STATE" | cut -d= -f2-)
        D=$(grep -m1 '^set:dim_screen=' "$STATE" | cut -d= -f2-)
        [ -n "$M" ] && settings put system screen_brightness_mode "$M"
        [ -n "$B" ] && settings put system screen_brightness "$B"
        [ -n "$A" ] && settings put system screen_auto_brightness_adj "$A"
        [ -n "$D" ] && settings put system dim_screen "$D"
      fi
      echo "▶ 已还原 [stock 出厂亮度]: mode=${M:-?} brightness=${B:-?} adj=${A:-?} dim_screen=${D:-?}"
      ;;
  esac
  echo "  当前: mode=$(settings get system screen_brightness_mode) adj=$(settings get system screen_auto_brightness_adj) dim=$(settings get system dim_screen)"
}

restore_packages() {
  [ -f "$STATE" ] || { echo "! 找不到原始快照 $STATE"; return 1; }
  echo "▶ 按快照还原后台包："
  grep '^pkg:' "$STATE" | while IFS= read -r line; do
    pkg=$(printf '%s\n' "$line" | cut -d: -f2)
    case "$pkg" in
      not_installed|com.xiaomi.finddevice|com.miui.cloudservice|com.miui.micloudsync|com.miui.cloudbackup) continue ;;
    esac
    en=$(printf '%s\n' "$line" | sed -n 's/.*enabled=\([0-9]*\).*/\1/p')
    hi=$(printf '%s\n' "$line" | sed -n 's/.*hidden=\([a-z]*\).*/\1/p')
    su=$(printf '%s\n' "$line" | sed -n 's/.*suspended=\([a-z]*\).*/\1/p')
    case "$en" in
      0|1) out=$(pm enable --user 0 "$pkg" 2>&1); [ -n "$out" ] && echo "  $out" ;;
    esac
    [ "$hi" = "true" ] && out=$(pm hide --user 0 "$pkg" 2>&1) && [ -n "$out" ] && echo "  $out"
    [ "$su" = "true" ] && out=$(pm suspend --user 0 "$pkg" 2>&1) && [ -n "$out" ] && echo "  $out"
    echo "  $pkg -> enabled(还原原值 ${en:-?})"
  done
  if [ -f "$STATE" ]; then
    AR=$(grep -m1 '^set:accelerometer_rotation=' "$STATE" | cut -d= -f2-)
    UR=$(grep -m1 '^set:user_rotation=' "$STATE" | cut -d= -f2-)
    [ -n "$AR" ] && settings put system accelerometer_rotation "$AR"
    [ -n "$UR" ] && settings put system user_rotation "$UR"
    echo "  ▶ 方向已还原: accel=${AR:-?} user=${UR:-?}"
  fi
}

ARG=${1:-}
case "$ARG" in
  boot40|bright|balanced|stock) apply_profile "$ARG" ;;
  restore) restore_packages; apply_profile stock ;;
  preset)
    shift
    sh "$MODDIR/tools/set_preset.sh" "$@"
    ;;
  drain)
    sh "$MODDIR/tools/drain_log.sh"
    echo "▶ 已写入后台耗电快照: $MODDIR/logs/drain.log"
    tail -n 22 "$MODDIR/logs/drain.log"
    ;;
  charge)
    shift
    CP="$MODDIR/charge.profile"
    P=${1:-status}
    case "$P" in
      cool|balanced|full)
        echo "$P" > "$CP"
        RT=$(cat /sys/class/power_supply/usb/real_type 2>/dev/null)
        case "$RT" in
          SDP|""|Unknown) : ;;
          *)
            CM=$(cat /sys/class/power_supply/usb/current_max 2>/dev/null)
            case "$P" in
              cool) T=3000000 ;;
              balanced) T=3800000 ;;
              full) T=${CM:-5000000} ;;
            esac
            [ -n "$CM" ] && [ "$T" -gt "$CM" ] && T="$CM"
            echo "$T" > "$MODDIR/charge.target" 2>/dev/null
            echo "$T" > /sys/class/power_supply/usb/input_current_limit 2>/dev/null
            ;;
        esac
        echo "▶ 已切换充电功率档: $P（cool≈3A/28W 降温 · balanced≈3.8A/36W · full=满速）"
        ;;
      status|"")
        P=$(cat "$CP" 2>/dev/null | tr -d ' \r\n'); [ -n "$P" ] || P=cool
        echo "▶ 当前充电功率档: $P"
        ;;
      *) echo "! 用法: charge cool|balanced|full|status" ;;
    esac
    ;;
  power)
    WP=$(sh "$MODDIR/tools/webui_power.sh" 2>/dev/null)
    gv() { printf '%s\n' "$WP" | sed -n "s/^$1=//p" | head -1; }
    CP=$(cat "$MODDIR/charge.profile" 2>/dev/null | tr -d ' \r\n'); [ -n "$CP" ] || CP=cool
    CT=$(cat "$MODDIR/charge.target" 2>/dev/null | tr -d ' \r\n')
    PORT_T=$(cat /sys/class/thermal/thermal_zone71/temp 2>/dev/null)
    PORT_C="--"; case "$PORT_T" in ''|*[!0-9]*) : ;; *) PORT_C=$(awk -v v="$PORT_T" 'BEGIN{printf "%.1f", v/1000}') ;; esac
    echo "════════ 实时充电功率 ════════"
    echo "  电池: $(gv BATT_POWER_W) W ($(gv BATT_VOLTAGE_V) V × $(gv BATT_CURRENT_A) A) | $(gv BATT_STATUS_LABEL) | 电量 $(gv BATT_CAPACITY)% | 温度 $(gv BATT_TEMP_C)°C"
    echo "  适配器: $(gv USB_TYPE_LABEL) ($(gv USB_REAL_TYPE)) | 输入 $(gv USB_POWER_W) W ($(gv USB_VOLTAGE_V) V × $(gv USB_CURRENT_A) A)$( [ "$(gv USB_NODE_UNRELIABLE)" = "1" ] && echo ' [估算]' )"
    echo "  限流: $(gv USB_ILIMIT_A) A / 最大 $(gv USB_CMAX_A) A | 适配器最大档 $(gv USB_VMAX_V) V | 档位 $CP | 目标 ${CT:-?}uA | Type-C口 ${PORT_C}°C | 屏幕 $(gv SCREEN_LABEL)"
    ;;
  clearlog)
    for L in drain.log power_history.log charge.log; do
      [ -f "$MODDIR/logs/$L" ] && : > "$MODDIR/logs/$L"
    done
    echo "▶ 已清空 logs/drain.log、power_history.log、charge.log（logs/drain_baseline.txt 保留）"
    ;;
  webui)
    echo "▶ 在 SukiSU Nova / KernelSU 管理器 → 模块 → 本模块 卡片上点击 WebUI（配置）即可打开控制台"
    echo "  页面入口: $MODDIR/webroot/index.html"
    echo "  后端脚本: tools/webui_power.sh（实时功率） / tools/webui_drain.sh（耗电统计）"
    ;;
  gaze-on|gaze-off|restart)
    export PATH=/system/bin:/system/xbin:/vendor/bin:/odm/bin:/product/bin
    . "$MODDIR/bin/aon_common.sh"
    case "$ARG" in
      gaze-on)
        settings put secure gaze_lock_screen_setting 1
        echo "人走锁屏已开启（5秒压暗/10秒熄屏，可能误熄屏）"
        ;;
      gaze-off)
        disable_gaze_lock
        echo "人走锁屏已关闭（修复调亮度误熄屏）"
        ;;
      restart)
        start_root_daemon
        disable_gaze_lock
        daemon_running && echo "AON daemon 已重启" || echo "AON daemon 启动失败"
        ;;
    esac
    ;;
  rotation)
    case "$2" in
      lock)
        settings put system accelerometer_rotation 0
        settings put system user_rotation 1
        echo "▶ 已锁定横屏: accelerometer_rotation=0 user_rotation=1"
        ;;
      auto)
        settings put system accelerometer_rotation 1
        echo "▶ 已恢复自动旋转: accelerometer_rotation=1"
        ;;
      *) echo "用法: sh $0 rotation lock|auto" ;;
    esac
    ;;
  *)
    CUR=$(cat "$PROFILE_FILE" 2>/dev/null | tr -d ' \r\n')
    case "$CUR" in
      boot40)   NEXT=bright ;;
      bright)   NEXT=balanced ;;
      balanced) NEXT=stock ;;
      *)        NEXT=boot40 ;;
    esac
    echo "══════════════════════════════"
    echo "  Y900 13 澎湃4移植版 综合修复"
    echo "  当前亮度档: ${CUR:-未设置}  →  切换到: $NEXT"
    echo "══════════════════════════════"
    apply_profile "$NEXT"
    ;;
esac
