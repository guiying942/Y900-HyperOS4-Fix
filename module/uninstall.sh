#!/system/bin/sh
# uninstall.sh — 卸载时按原始快照还原后台包与亮度设置，并清理所有 bind mount 与 DAP 守护
STATE="/data/adb/.y900_h4_fix.state"

# 1) 清理静态 bind mount（umount 后自动回到 dm-verity 底层原厂文件）
for F in /vendor/etc/dolby/dax-default.xml \
         /vendor/etc/displayconfig/display_id_4630947039571902850.xml \
         /vendor/etc/displayconfig/display_id_4630947039571902851.xml \
         /vendor/etc/displayconfig/display_id_4630947075271898515.xml; do
  u=0
  while mountpoint "$F" >/dev/null 2>&1 && [ "$u" -lt 10 ]; do
    umount "$F" 2>/dev/null || break
    u=$((u + 1))
  done
done

# 2) 停止 DAP 守护 + 还原 Dolby HT 属性到本机原值
pkill -f 'com\.y900\.dolbyhook\.Main$' 2>/dev/null
resetprop -p ro.vendor.audio.adsp.dolbyht true 2>/dev/null
resetprop persist.vendor.audio.dolby.dynamic.scenario true 2>/dev/null
resetprop persist.vendor.audio.effectimplenter dolby 2>/dev/null

# 3) 还原后台包与亮度设置
[ -f "$STATE" ] || exit 0
grep '^pkg:' "$STATE" | while IFS= read -r line; do
  pkg=$(printf '%s\n' "$line" | cut -d: -f2)
  case "$pkg" in
    not_installed|""|com.xiaomi.finddevice|com.miui.cloudservice|com.miui.micloudsync|com.miui.cloudbackup) continue ;;
  esac
  en=$(printf '%s\n' "$line" | sed -n 's/.*enabled=\([0-9]*\).*/\1/p')
  hi=$(printf '%s\n' "$line" | sed -n 's/.*hidden=\([a-z]*\).*/\1/p')
  su=$(printf '%s\n' "$line" | sed -n 's/.*suspended=\([a-z]*\).*/\1/p')
  case "$en" in
    0|1) pm enable --user 0 "$pkg" >/dev/null 2>&1 ;;
  esac
  [ "$hi" = "true" ] && pm hide --user 0 "$pkg" >/dev/null 2>&1
  if [ "$su" = "true" ]; then
    pm suspend --user 0 "$pkg" >/dev/null 2>&1
  else
    pm unsuspend --user 0 "$pkg" >/dev/null 2>&1
  fi
done

M=$(grep -m1 '^set:screen_brightness_mode=' "$STATE" | cut -d= -f2-)
B=$(grep -m1 '^set:screen_brightness=' "$STATE" | cut -d= -f2-)
A=$(grep -m1 '^set:screen_auto_brightness_adj=' "$STATE" | cut -d= -f2-)
D=$(grep -m1 '^set:dim_screen=' "$STATE" | cut -d= -f2-)
[ -n "$M" ] && settings put system screen_brightness_mode "$M" >/dev/null 2>&1
[ -n "$B" ] && settings put system screen_brightness "$B" >/dev/null 2>&1
[ -n "$A" ] && settings put system screen_auto_brightness_adj "$A" >/dev/null 2>&1
[ -n "$D" ] && settings put system dim_screen "$D" >/dev/null 2>&1

# 还原屏幕方向（安装前为自动旋转/竖屏）
AR=$(grep -m1 '^set:accelerometer_rotation=' "$STATE" | cut -d= -f2-)
UR=$(grep -m1 '^set:user_rotation=' "$STATE" | cut -d= -f2-)
[ -n "$AR" ] && settings put system accelerometer_rotation "$AR" >/dev/null 2>&1
[ -n "$UR" ] && settings put system user_rotation "$UR" >/dev/null 2>&1

# 还原快充相关设置与游戏慢充属性
for K in key_fast_charge_enabled fast_charger_mode phone_is_fast_charge; do
  V=$(grep -m1 "^set:${K}=" "$STATE" | cut -d= -f2-)
  if [ -n "$V" ] && [ "$V" != "null" ]; then
    settings put secure "$K" "$V" >/dev/null 2>&1
  else
    settings delete secure "$K" >/dev/null 2>&1
  fi
done
G=$(grep -m1 '^prop:persist.sys.game_slow_charge=' "$STATE" | cut -d= -f2-)
[ -n "$G" ] && resetprop -p persist.sys.game_slow_charge "$G" >/dev/null 2>&1

# 5) 还原 AON 注视修复（并入自 TB522FU 注视功能修复模块 v2.0）
MODDIR=${0%/*}
export PATH=/system/bin:/system/xbin:/vendor/bin:/odm/bin:/product/bin
wpid=$(cat "$MODDIR/aon_watch.pid" 2>/dev/null)
[ -n "$wpid" ] && kill "$wpid" 2>/dev/null || true
pkill -f "aon_watch.sh" 2>/dev/null || true
rm -f "$MODDIR/aon_watch.pid"
pkill -x aon_daemon.bin 2>/dev/null || true
sleep 1
setprop ctl.start tb522fu_aon_daemon 2>/dev/null || true
AON_STATE=/data/adb/.tb522fu_aonfix.state
if [ -f "$AON_STATE" ]; then
  for key in gaze_lock_screen_setting adaptive_sleep miui_people_near_screen_on; do
    val=$(grep -m1 "^${key}=" "$AON_STATE" | cut -d= -f2-)
    [ -n "$val" ] && [ "$val" != "null" ] && settings put secure "$key" "$val" >/dev/null 2>&1
  done
fi
exit 0
