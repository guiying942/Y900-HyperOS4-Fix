#!/system/bin/sh
# verify.sh — 五项完整适配一键诊断
MODDIR=${0%/*}
MODDIR=${MODDIR%/*}
STATE="/data/adb/.y900_h4_fix.state"
sha() { sha256sum "$1" 2>/dev/null | awk '{print $1}'; }

echo "════════════════════════════════════════"
echo "  Y900 13 澎湃4移植版 综合修复 v3.1 诊断"
echo "════════════════════════════════════════"
echo "平台: $(getprop ro.board.platform)  版本: $(getprop ro.build.display.id)  SDK: $(getprop ro.build.version.sdk)"
echo

echo "--- [1] 电池容量 12700mAh RRO ---"
BSHA=$(sha /product/overlay/BatteryCapOverlay.apk)
BEXP=694dc5f5cf62423542bbed84efc730586722ab1cd95433f38843945f8d710d4d
[ "$BSHA" = "$BEXP" ] && echo "  BatteryCapOverlay.apk: PASS 内置同指纹(12700mAh)" || echo "  BatteryCapOverlay.apk: SKIP sha=$BSHA"
dumpsys batterystats 2>/dev/null | grep -im1 'Estimated battery capacity'
echo

echo "--- [2] HDR 亮度滑条 sdrHdrRatioMap（期望 52 点平滑曲线） ---"
for P in /vendor/etc/displayconfig/display_id_4630947039571902850.xml \
         /vendor/etc/displayconfig/display_id_4630947039571902851.xml \
         /vendor/etc/displayconfig/display_id_4630947075271898515.xml; do
  [ -f "$P" ] || { echo "  $(basename "$P"): 缺失"; continue; }
  N=$(grep -c '<sdrNits>' "$P" 2>/dev/null)
  H8=$(grep -c '<hdrRatio>8.000</hdrRatio>' "$P" 2>/dev/null)
  if [ "$N" = "52" ] && [ "$H8" = "0" ]; then
    echo "  $(basename "$P"): PASS 52点曲线已生效"
  elif [ "$N" = "2" ] && [ "$H8" = "1" ]; then
    echo "  $(basename "$P"): FAIL 仍为原厂2点8.0异常曲线（请重启）"
  else
    echo "  $(basename "$P"): SKIP points=$N hdr8=$H8"
  fi
done
echo

echo "--- [3] 杜比视界 P7.6 / C2（本机架构） ---"
for L in c2.dolby.vision.dec.so c2.dolby.vision.sec.dec.so libdolbydecoderprocessor.so; do
  F=/vendor/lib64/$L
  [ -f "$F" ] && echo "  $L: PASS exists $(wc -c < "$F" | tr -d ' ')B" || echo "  $L: 缺失"
done
echo "  注: 本机为 c2.dolby.vision.dec.so（C2DolbyDecoder），isValidProfileAndCcid"
echo "      支持表含 profile=7 (ccid 0/1)，原生覆盖 P7.6(dvhe.07.06)；不套用澎湃3 旧 HEVC 补丁。"
echo

echo "--- [4] 账号与云服务（归属独立模块 Y900_AccountCloud_Fix v1.1） ---"
echo "  账号页闪退 / 查找设备按需可用+空闲智能限流 / 云备份恢复诊断："
echo "  su -c 'sh /data/adb/modules/y900_account_cloud_fix/tools/verify.sh'"
echo "  当前活跃唤醒锁: $(dumpsys power 2>/dev/null | sed -n '/Wake Locks: size=/,/Suspend Blockers:/p' | grep -c 'WAKE_LOCK') 条"
echo

echo "--- [5] 开机亮度 (~40%) / 亮屏设置 ---"
echo "  screen_brightness_mode      = $(settings get system screen_brightness_mode) (boot40 期望 0=手动)"
echo "  screen_brightness           = $(settings get system screen_brightness) (boot40 期望 102/255 ≈ 40%)"
echo "  screen_auto_brightness_adj  = $(settings get system screen_auto_brightness_adj)"
echo "  dim_screen                  = $(settings get system dim_screen)"
echo "  亮度档位: $(cat "$MODDIR/brightness.profile" 2>/dev/null || echo 未设置)"
echo "  系统默认亮度 mScreenBrightnessDefault=0.0747 (开机黑屏根因，靠等待 settings 就绪后锁定 40% 绕过)"
[ -f "$MODDIR/logs/boot_brightness.log" ] && { echo "  boot_brightness.log:"; tail -n 10 "$MODDIR/logs/boot_brightness.log"; }
echo

echo "--- [6] 杜比全景声 dax-default.xml + audioserver 稳定性 ---"
DAX=/vendor/etc/dolby/dax-default.xml
DSHA=$(sha "$DAX")
case "$DSHA" in
  43b58a04bae73c96fca95c6a5f82c4d4f1cdd51f9201d3c8f977afa3da587fe7) echo "  dax: PASS boost2 调音已挂载" ;;
  260294654b99ecc9993a3ec4c2871eedec7e13517ec151bd5bfc2fab0c14001f) echo "  dax: PASS boost 调音已挂载" ;;
  dbbc298f890bf928e42c569c358cd4e1b3460deaf245af6a93ee76d1c9da324b|a1d7812d61e9da54c35ea3764823e61d5392ec43fc4cfb9cd2379c7873e0c0b2)
    echo "  dax: SKIP 仍为 stock（请重启或 action.sh preset boost2）" ;;
  *) echo "  dax: SKIP sha=$DSHA" ;;
esac
echo "  当前预设: $(cat "$MODDIR/preset.current" 2>/dev/null || echo 未设置)"
DPID=""
for _d in /proc/[0-9]*; do
  [ -r "$_d/cmdline" ] || continue
  if tr '\0' ' ' < "$_d/cmdline" 2>/dev/null | grep -q 'com\.y900\.dolbyhook\.Main'; then
    DPID=${_d#/proc/}; break
  fi
done
echo "  DAP hook 进程: ${DPID:-未运行(预期，默认禁用以避免崩溃)}"
echo "  opt-in 开关: $([ -f "$MODDIR/dap_hook.enable" ] && echo 开启 || echo 关闭)"
echo "  audioserver: pid=$(pidof audioserver) svc=$(getprop init.svc.audioserver)"
CRASHN=$(logcat -b crash -d 2>/dev/null | grep -c 'EffectDapController::setParam')
echo "  历史 EffectDapController::setParam 崩溃数: $CRASHN (本版应为0或仅历史残留)"
echo "  系统原生杜比服务: daxservice=$(pidof com.dolby.daxservice) dms-hal=$(getprop init.svc.dms-hal) c2-dax=$(getprop init.svc.vendor-dolby-media-c2-hal)"
echo "  Dolby HT 崩溃路径(应全关): adsp.dolbyht=$(getprop ro.vendor.audio.adsp.dolbyht) dynamic=$(getprop persist.vendor.audio.dolby.dynamic.scenario) effectimplenter=$(getprop persist.vendor.audio.effectimplenter)"
echo

echo "--- [7] 开机横屏锁定（修复重启变竖屏） ---"
AR=$(settings get system accelerometer_rotation 2>/dev/null)
UR=$(settings get system user_rotation 2>/dev/null)
DW=$(dumpsys window 2>/dev/null | grep -m1 'Display{#0 state=ON size=')
echo "  accelerometer_rotation = $AR (期望 0)"
echo "  user_rotation          = $UR (期望 1=横屏; 0=竖屏)"
echo "  $DW"
if [ "$AR" = "0" ] && [ "$UR" = "1" ]; then echo "  [PASS 横屏已锁定]"; else echo "  [FAIL 未锁定横屏，请重启或 action.sh rotation lock]"; fi
echo

echo "--- [8] 66W 快充状态 ---"
echo "  real_type          = $(cat /sys/class/power_supply/usb/real_type 2>/dev/null) (SDP=电脑USB 500mA)"
echo "  usb/voltage_now    = $(cat /sys/class/power_supply/usb/voltage_now 2>/dev/null) uV"
echo "  usb/current_now    = $(cat /sys/class/power_supply/usb/current_now 2>/dev/null) uA"
echo "  usb/voltage_max    = $(cat /sys/class/power_supply/usb/voltage_max 2>/dev/null) uV"
echo "  usb/current_max    = $(cat /sys/class/power_supply/usb/current_max 2>/dev/null) uA"
echo "  input_current_limit= $(cat /sys/class/power_supply/usb/input_current_limit 2>/dev/null) uA"
echo "  restrict_chg       = $(cat /sys/class/qcom-battery/restrict_chg 2>/dev/null) (期望 0)"
echo "  game_slow_charge   = $(getprop persist.sys.game_slow_charge) (期望 0)"
echo "  fast_charge keys   = $(settings get secure key_fast_charge_enabled)/$(settings get secure fast_charger_mode)/$(settings get secure phone_is_fast_charge)"
AVCN=$(dmesg 2>/dev/null | grep -c 'denied.*real_type')
echo "  real_type SELinux 拒绝日志条数: $AVCN (新增应为 0)"
echo

echo "--- [10] 后台耗电统计 / 实时功率 / WebUI ---"
WP=$(sh "$MODDIR/tools/webui_power.sh" 2>/dev/null)
WD=$(sh "$MODDIR/tools/webui_drain.sh" 2>/dev/null)
gv() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -1; }
echo "  实时功率: 电池 $(gv "$WP" BATT_POWER_W)W ($(gv "$WP" BATT_VOLTAGE_V)V × $(gv "$WP" BATT_CURRENT_A)A) | 适配器 $(gv "$WP" USB_TYPE_LABEL) 输入 $(gv "$WP" USB_POWER_W)W"
echo "  耗电趋势(最近10分钟): $(gv "$WD" DRAIN_PCT_PER_H)%/h, $(gv "$WD" DRAIN_MAH_PER_H)mAh/h, 采样 $(gv "$WD" DRAIN_SAMPLES) 个/$(gv "$WD" DRAIN_SPAN_S)s"
echo "  活跃唤醒锁: $(gv "$WD" WL_ACTIVE) 条 | 查找设备: proc=$(gv "$WD" FD_PROC) jobs=$(gv "$WD" FD_JOBS) wake=$(gv "$WD" FD_WAKE_MS)ms"
echo "  WebUI: $([ -f "$MODDIR/webroot/index.html" ] && echo 'PASS webroot/index.html 存在（管理器模块页可打开配置界面）' || echo 'FAIL 缺少 webroot/index.html')"
echo "  10s 电源采样: $([ -f "$MODDIR/logs/power_history.log" ] && echo "PASS $(wc -l < "$MODDIR/logs/power_history.log" | tr -d ' ') 行" || echo '尚未生成（重启后开始采样）')"
[ -f "$MODDIR/logs/drain.log" ] && { echo "  logs/drain.log 尾部:"; tail -n 12 "$MODDIR/logs/drain.log"; } || echo "  logs/drain.log 尚未生成（重启后每 5 分钟自动记录，或执行 action.sh drain）"
echo

echo "--- [11] AON 注视功能（已并入注视修复 v2.0） ---"
sh "$MODDIR/tools/verify_aon.sh" | sed -n '3,12p'
echo

echo "--- [9] 原始快照 / 日志 ---"
[ -f "$STATE" ] && echo "  快照存在: $STATE" || echo "  快照缺失"
[ -f "$MODDIR/logs/post-fs-data.log" ] && { echo "  post-fs-data.log 尾部:"; tail -n 12 "$MODDIR/logs/post-fs-data.log"; }
echo "════════════════════════════════════════"
