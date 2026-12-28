#!/system/bin/sh
# v2.3 supervisor: AON daemon + 注视设置看护（合盖/息屏待机优化）
# - 亮屏：保持 root daemon 存活、gaze_lock=0、IPC 权限修正
# - 息屏/合盖：暂停 root AON daemon（本移植 presence 恒报 absent，近屏亮/注视无实际
#   收益；daemon 运行时约 700 行/秒写 aon_evt 并刷爆 logcat，是待机最大唤醒源之一）；
#   息屏期间不调用 settings（每次都是一次 cmd 进程唤醒，且 gaze 设置只在亮屏有意义）、
#   getprop 初始化守护检查降到每 6 轮 ≈30s；亮屏立即恢复 daemon。
MODDIR="$(cd "${0%/*}/.." && pwd)"
. "$MODDIR/bin/aon_common.sh"
export PATH=/system/bin:/system/xbin:/vendor/bin:/odm/bin:/product/bin
if [ -r "$MODDIR/tools/screen_state.sh" ]; then . "$MODDIR/tools/screen_state.sh"; else screen_on(){ return 0; }; fi

tick=0
paused=-1
check_init=1
while true; do
    tick=$((tick + 1))
    if screen_on; then _on=1; else _on=0; fi

    # 1) init rc daemon 始终停止（硬编码 uid 10211 会崩溃循环触发 flags 重置）
    #    亮屏/刚息屏时每轮检查，息屏静置后每 6 轮(≈30s)一次，减少 getprop 唤醒
    if [ "$_on" = "1" ] || [ "$check_init" = "1" ] || [ $((tick % 6)) -eq 0 ]; then
        if [ "$(getprop init.svc.tb522fu_aon_daemon 2>/dev/null)" != "stopped" ]; then
            stop_init_daemon
        fi
        [ "$_on" = "0" ] && check_init=0
    fi

    if [ "$_on" = "0" ]; then
        # 息屏/合盖：暂停 root daemon，停止相机 presence 轮询与事件/日志洪水
        if [ "$paused" != "1" ]; then
            for _p in $(pidof aon_daemon.bin 2>/dev/null); do kill "$_p" 2>/dev/null; done
            paused=1
            check_init=1
        fi
        sleep 5
        continue
    fi

    # 亮屏：恢复/保持 daemon（start_root_daemon 内部先 pkill 再启动，保证单实例）
    if [ "$paused" != "0" ] || ! daemon_running; then
        start_root_daemon
        paused=0
        tick=0
    fi
    # 2) gaze_lock 必须为 0（防误判 5s 变暗 / 10s 熄屏）；仅亮屏每 12 轮 ≈60s 复查；
    #    开机早期 settings 服务未就绪时的报错直接忽略，留待下一轮复查
    if [ $((tick % 12)) -eq 0 ]; then
        _gz=$(settings get secure gaze_lock_screen_setting 2>/dev/null)
        case "$_gz" in
            ''|*Failure*|*Exception*|null) : ;;
            *) [ "$_gz" != "0" ] && disable_gaze_lock ;;
        esac
    fi
    # 3) Repair IPC permissions on drift
    if [ $((tick % 2)) -eq 0 ] && ! ipc_ok; then
        fix_ipc
    fi
    sleep 5
done
