#!/system/bin/sh
export PATH=/system/bin:/system/xbin:/vendor/bin:/odm/bin:/product/bin
MODDIR=${0%/*}
MODDIR=${MODDIR%/tools}
. "$MODDIR/bin/aon_common.sh"

echo "════════════════════════════════════════"
echo "  TB522FU AON Gaze Fix v2.0 诊断"
echo "════════════════════════════════════════"
echo "app UID       : $(aon_app_uid)  (rc 硬编码 10211)"
echo "root daemon   : $(daemon_running && echo 'PASS running' || echo 'FAIL stopped')"
echo "init.svc      : $(getprop init.svc.tb522fu_aon_daemon)"
echo "crash flag    : $(getprop sys.init.updatable_crashing_process_name)"
echo "IPC           : $(ipc_ok && echo 'PASS ok' || echo 'FAIL broken')"
echo "gaze_lock     : $(settings get secure gaze_lock_screen_setting)  (0=已修复不误熄屏)"
echo "adaptive_sleep: $(settings get secure adaptive_sleep)"
echo "near_screen_on: $(settings get secure miui_people_near_screen_on)"
echo "screen_off_to : $(settings get system screen_off_timeout) ms"
echo "watch pid     : $(cat "$MODDIR/aon_watch.pid" 2>/dev/null)"
echo "snapshot      : $([ -f "$STATE" ] && echo exists || echo missing)"
echo "════════════════════════════════════════"
