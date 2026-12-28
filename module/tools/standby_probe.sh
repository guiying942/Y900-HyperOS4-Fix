#!/system/bin/sh
# standby_probe.sh — 只读待机诊断（合盖/息屏前后对比用）
# 查看: 屏态节点、深睡/唤醒锁、Top CPU 进程、Doze 状态、耗电节点
MODDIR=${0%/*}
MODDIR=${MODDIR%/*}
[ -r "$MODDIR/tools/screen_state.sh" ] && . "$MODDIR/tools/screen_state.sh"
echo "===== standby probe $(date '+%F %T') ====="
if type screen_on >/dev/null 2>&1; then
  screen_on && echo "screen_on=1" || echo "screen_on=0"
fi
echo "--- backlight / panel nodes ---"
for f in /sys/class/backlight/*/brightness /sys/class/backlight/*/actual_brightness \
         /sys/class/backlight/*/power_state /sys/class/leds/*backlight*/brightness; do
  [ -r "$f" ] && echo "  $f=$(cat "$f" 2>/dev/null)"
done
echo "--- power ---"
dumpsys power 2>/dev/null | grep -E "mWakefulness=|mWakeLockSummary=|mHoldingDisplaySuspendBlocker=|mHoldingWakeLock" | head -8
echo "--- suspend stats ---"
for f in /sys/power/suspend_stats/success /sys/power/suspend_stats/fail /sys/power/suspend_stats/last_failed_dev; do
  [ -r "$f" ] && echo "  ${f##*/}=$(cat "$f" 2>/dev/null)"
done
echo "--- deviceidle ---"
dumpsys deviceidle 2>/dev/null | grep -E "mState=|mLightState=|mDeepEnabled=" | head -5
echo "--- battery ---"
dumpsys battery 2>/dev/null | grep -E "level:|status:|temperature:|voltage:" | head -5
for k in current_now capacity status; do
  [ -r "/sys/class/power_supply/battery/$k" ] && echo "  battery/$k=$(cat "/sys/class/power_supply/battery/$k" 2>/dev/null)"
done
echo "--- active wake locks ---"
dumpsys power 2>/dev/null | sed -n '/Wake Locks: size=/,/Suspend Blockers:/p' | head -25
echo "--- top cpu processes ---"
top -b -n 1 -m 12 2>/dev/null | head -20 || top -n 1 2>/dev/null | head -20
echo "--- module loops ---"
for d in /proc/[0-9]*; do
  c=$(tr '\0' ' ' < "$d/cmdline" 2>/dev/null)
  case "$c" in
    *y900_pen_bridge*|*y900_hyperos4_fix*|*account_cloud_fix*|*aon_watch*|*aon_daemon*)
      echo "  ${d#/proc/} $(cat "$d/stat" 2>/dev/null | awk '{print $3}') :: $c" ;;
  esac
done | head -30
echo "===== end ====="
