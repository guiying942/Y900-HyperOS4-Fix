# Common helpers for TB522FU AON fix module v2. Strict Enforcing only.
APPDIR=/data/user_de/0/futureharmony.tb522fu.aon
DIR=$APPDIR/files
CMD=$DIR/aon_cmd
EVT=$DIR/aon_evt
DAEMON=/system_ext/bin/aon_daemon.bin
STATE=/data/adb/.tb522fu_aonfix.state

aon_app_uid() {
    cmd package list packages -U futureharmony.tb522fu.aon 2>/dev/null | awk '{print $2}' | cut -d: -f2 | head -n 1
}

daemon_running() {
    pidof aon_daemon.bin >/dev/null 2>&1
}

# RC service tb522fu_aon_daemon is hardcoded to user 10211 and crashes (exit 1)
# after data wipe when app UID drifts. Keep it stopped so init stops looping and
# stops tripping flags_health_check UPDATABLE_CRASHING (which resets system flags).
stop_init_daemon() {
    setprop ctl.stop tb522fu_aon_daemon 2>/dev/null || true
    i=0
    while [ "$(getprop init.svc.tb522fu_aon_daemon 2>/dev/null)" != "stopped" ] && [ "$i" -lt 20 ]; do
        sleep 0.5; i=$((i + 1))
    done
}

fix_ipc() {
    _uid=$(aon_app_uid)
    if [ -n "$_uid" ] && [ -d "$APPDIR" ]; then
        chown "$_uid:$_uid" "$APPDIR" 2>/dev/null || true
        chmod 0700 "$APPDIR" 2>/dev/null || true
    fi
    mkdir -p "$DIR" 2>/dev/null || true
    if [ ! -f "$CMD" ]; then : > "$CMD" 2>/dev/null || true; fi
    if [ ! -f "$EVT" ]; then : > "$EVT" 2>/dev/null || true; fi
    chown 0:0 "$CMD" "$EVT" 2>/dev/null || true
    chmod 0666 "$CMD" "$EVT" 2>/dev/null || true
    chcon u:object_r:privapp_data_file:s0 "$CMD" "$EVT" 2>/dev/null || true
}

ipc_ok() {
    [ -f "$CMD" ] && [ -f "$EVT" ] || return 1
    [ "$(stat -c %u "$CMD" 2>/dev/null)" = "0" ] || return 1
    [ "$(stat -c %a "$CMD" 2>/dev/null)" = "666" ] || return 1
    [ "$(stat -c %a "$EVT" 2>/dev/null)" = "666" ] || return 1
    [ "$(stat -c %u "$EVT" 2>/dev/null)" = "0" ] || return 1
    return 0
}

start_root_daemon() {
    stop_init_daemon
    pkill -x aon_daemon.bin 2>/dev/null || true
    sleep 1
    fix_ipc
    # aon_daemon domain already has mlstrustedsubject + dac_override;
    # running as root makes CAP_DAC_OVERRIDE effective regardless of app UID.
    setsid /system/bin/runcon u:r:aon_daemon:s0 "$DAEMON" --daemon "$CMD" "$EVT" 0 1 15 2 480 360 3 </dev/null >/dev/null 2>&1 &
    sleep 1
}

# v2: disable aggressive "人走锁屏". When Camera3 AON presence is misdetected as
# absent (never reports odd mask on this port), stock watcher dims to 4% at 5s
# and sends KEYCODE_SLEEP at 10s -> brightness drops / screen off while adjusting
# brightness. Keep adaptive_sleep (注视不熄屏) and near-screen-on enabled.
disable_gaze_lock() {
    settings put secure gaze_lock_screen_setting 0 2>/dev/null || true
}

snapshot_settings() {
    if [ ! -f "$STATE" ]; then
        {
            echo "gaze_lock_screen_setting=$(settings get secure gaze_lock_screen_setting 2>/dev/null)"
            echo "adaptive_sleep=$(settings get secure adaptive_sleep 2>/dev/null)"
            echo "miui_people_near_screen_on=$(settings get secure miui_people_near_screen_on 2>/dev/null)"
        } > "$STATE" 2>/dev/null || true
    fi
}
