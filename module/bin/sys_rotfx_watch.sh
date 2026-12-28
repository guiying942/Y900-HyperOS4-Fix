#!/system/bin/sh
# TB522FU rotation-aware stereo routing v2 (standby-aware replacement for ROM v1)
# 行为与 ROM v1 一致：
#   landscape ROTATION_90  -> mode 0 passthrough (viewer-left = speaker-left)
#   landscape ROTATION_270 -> mode 1 L/R swap (device flipped 180deg)
#   portrait  ROTATION_0/180 -> mode 2 downmix mono
# 仅待机降耗：
#  - 背光 sysfs 判断息屏/合盖（read 内建，零 fork）；息屏后不再 dumpsys window
#    （原脚本每 0.2s 一次 dumpsys，息屏也不停，CPU 无法进入 suspend）。
#  - 亮屏时 1s 轮询一次旋转（原 0.2s），路由切换延迟 ≤1s。
MODE_FILE=/data/misc/audio/rotfx_mode
BL=/sys/class/backlight/panel0-backlight/brightness
umask 022

prev=-1
while true; do
    b=""
    read -r b < "$BL" 2>/dev/null
    case "$b" in
        ''|*[!0-9]*) b=1 ;;
    esac
    if [ "$b" -le 0 ]; then
        # 息屏/合盖：保持上次路由模式，停止 dumpsys 轮询
        sleep 3
        continue
    fi
    rot=$(dumpsys window 2>/dev/null | grep -m1 'mCurrentRotation=' | sed 's/.*mCurrentRotation=//' | tr -d ' \r')
    case "$rot" in
        ROTATION_90)  m=0 ;;
        ROTATION_270) m=1 ;;
        ROTATION_0|ROTATION_180)  m=2 ;;
        *) m=$prev ;;
    esac
    if [ "$m" != "$prev" ] && [ "$m" -ge 0 ] 2>/dev/null; then
        if echo "$m" > "$MODE_FILE" 2>/dev/null; then
            chmod 644 "$MODE_FILE" 2>/dev/null
            prev=$m
        fi
    fi
    sleep 1
done
