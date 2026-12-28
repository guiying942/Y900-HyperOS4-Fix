#!/system/bin/sh
# TB522FU AON watcher v10 (standby-aware replacement for ROM v8)
#
# 行为与 ROM 内置 v8 一致（注视不熄屏 / 靠近亮屏 / 人走锁屏先变暗再黑屏），
# 针对息屏/合盖待机降耗：
#  - 时间基准改用 boot_epoch + /proc/uptime，循环内不再 fork date
#  - 背光/max 读取改用 read 内建，不再 fork cat
#  - 息屏（state=0）时不刷新设置、不调用 dumpsys power（v8 每 10s 全量刷一次）
#  - 息屏时 AON daemon 由模块 supervisor 暂停（见 bin/aon_watch.sh v2.2），
#    本脚本息屏后完全跳过事件解析/心跳/判定，仅 2s 一次轻量读背光等待亮屏
#  - CMD/EVT 权限只在启动时修正一次（v8 每轮 chmod）
DIR=/data/user_de/0/futureharmony.tb522fu.aon/files
EVT=$DIR/aon_evt
CMD=$DIR/aon_cmd
BL=/sys/class/backlight/panel0-backlight

GRACE=8
AWAY=10
DIM_AT=5
DIM_PCT=4
CFG_TTL=10
LEAD=3
POKE_X=1
POKE_Y=1

boot_epoch=$(date +%s)
read -r _up _ < /proc/uptime 2>/dev/null
epoch_base=$((boot_epoch - ${_up%%.*}))

last_present=0
absent_since=0
last_poke=0
cfg_ts=0
near=0
gaze=0
attn=0
dim_lead=9
prev_state=-1
pre_dim=0
orig_b=0
dim_b=0
timeout=15
dim_dur=8

read -r bm < "$BL/max_brightness" 2>/dev/null
case "$bm" in ''|*[!0-9]*) bm=4095 ;; esac

load_cfg() {
  near=$(settings get secure miui_people_near_screen_on 2>/dev/null)
  gaze=$(settings get secure gaze_lock_screen_setting 2>/dev/null)
  attn=$(settings get secure adaptive_sleep 2>/dev/null)
  tms=$(settings get system screen_off_timeout 2>/dev/null)
  timeout=15
  case "$tms" in
    ''|*[!0-9]*) ;;
    *) timeout=$((tms / 1000)) ;;
  esac
  # 有效超时：锁屏时 WMS 会覆盖（dumpsys power: Screen off timeout: 10000 ms）
  # 有效变暗时长：mEffectivePostDimTimeout≈4499ms
  dp=$(dumpsys power 2>/dev/null)
  if [ -n "$dp" ]; then
    ts=$(printf '%s\n' "$dp" | grep -m1 "Screen off timeout:" | tr -dc '0-9')
    pd=$(printf '%s\n' "$dp" | grep -m1 "mEffectivePostDimTimeout=" | sed 's/.*=//' | tr -dc '0-9')
    if [ -n "$ts" ] && [ "$ts" -ge 5000 ]; then timeout=$((ts / 1000)); fi
  fi
  if [ "$timeout" -lt 5 ]; then timeout=5; fi
  if [ -n "$pd" ] && [ "$pd" -gt 0 ] && [ "$pd" -lt $((timeout * 1000)) ]; then
    dim_dur=$((pd / 1000))
  else
    dim_dur=$((timeout * 3 / 10))
    if [ "$dim_dur" -gt 18 ]; then dim_dur=18; fi
    if [ "$dim_dur" -gt $((timeout - 6)); then dim_dur=$((timeout - 6)); fi
  fi
  if [ "$dim_dur" -lt 1 ]; then dim_dur=1; fi
  dim_lead=$((timeout - dim_dur - LEAD))
  if [ "$dim_lead" -lt 1 ]; then dim_lead=1; fi
  cfg_ts=$now
}

restore_bright() {
  if [ "$pre_dim" = "1" ] && [ "$orig_b" -gt 0 ]; then
    echo "$orig_b" > "$BL/brightness" 2>/dev/null
  fi
  pre_dim=0
}

# 首次运行修正 IPC 权限（之后每轮不再 chmod，避免无谓 fork）
if [ ! -d "$DIR" ]; then
  mkdir -p "$DIR" 2>/dev/null
  chmod 0777 "$DIR" 2>/dev/null
fi
[ -f "$CMD" ] || : > "$CMD" 2>/dev/null
[ -f "$EVT" ] || : > "$EVT" 2>/dev/null
chmod 0666 "$CMD" "$EVT" 2>/dev/null

read -r _up _ < /proc/uptime 2>/dev/null
boot_ts=$((epoch_base + ${_up%%.*}))

while true; do
  # 时间基准：epoch = boot_epoch + uptime，避免每轮 fork date
  read -r _up _ < /proc/uptime 2>/dev/null
  now=$((epoch_base + ${_up%%.*}))

  # 启动后前 5s 只写心跳、忽略残留事件
  if [ $((now - boot_ts)) -lt 5 ]; then
    echo -n "state=start 0 1 15 2 480 360 3 seq=${now}" > "$CMD" 2>/dev/null
    sleep 1
    continue
  fi

  # 1) 背光 sysfs 判断屏幕状态：0=熄灭 1=变暗 2=亮
  read -r b < "$BL/brightness" 2>/dev/null
  case "$b" in ''|*[!0-9]*) sleep 1; continue ;; esac
  state=2
  if [ "$b" -le 0 ]; then
    state=0
  elif [ $((b * 50)) -le "$bm" ]; then
    state=1
  fi

  # 2) 息屏/合盖：daemon 已由 supervisor 暂停，不写心跳、不解析事件、不判定
  if [ "$state" = "0" ]; then
    if [ "$prev_state" != "0" ]; then
      pre_dim=0
      absent_since=$now
      prev_state=0
    fi
    sleep 2
    continue
  fi

  # 3) 亮屏心跳，保持 daemon 注册
  echo -n "state=start 0 1 15 2 480 360 3 seq=${now}" > "$CMD" 2>/dev/null

  # 4) 状态切换（或亮屏时缓存过期）才刷新设置
  if [ "$state" != "$prev_state" ]; then
    load_cfg
  elif [ $((now - cfg_ts)) -ge "$CFG_TTL" ]; then
    load_cfg
  fi
  if [ "$state" != "$prev_state" ]; then
    w=$(dumpsys power 2>/dev/null | grep -m1 "mWakefulness=")
    case "$w" in *Awake*) ;; *) state=0 ;; esac
    if [ "$state" = "0" ]; then
      pre_dim=0
      absent_since=$now
      prev_state=0
      sleep 1
      continue
    fi
    if [ "$prev_state" = "0" ]; then last_poke=$now; absent_since=$now; fi
    prev_state=$state
  fi

  # 5) AON 最新事件：mask&1=1 表示有人（只取最后一行，避免多级管道多次 fork）
  line=$(tail -n 1 "$EVT" 2>/dev/null)
  present=0
  case "$line" in
    "EVT pres=0"*)
      present=0
      ;;
    "EVT b=1 "*vals=*)
      vals=${line#*vals=}
      m=${vals%%,*}
      case "$m" in
        ''|*[!0-9]*) ;;
        *) [ $((m & 1)) -ne 0 ] && present=1 ;;
      esac
      ;;
  esac

  poke=0

  if [ "$present" = "1" ]; then
    if [ "$pre_dim" = "1" ]; then restore_bright; fi
    last_present=$now
    absent_since=0
    # 6) 变暗 -> 恢复亮度（靠近亮屏 或 注视不熄屏）
    if [ "$state" = "1" ] && [ $((now - last_poke)) -ge 2 ]; then
      if [ "$near" = "1" ] || [ "$attn" = "1" ]; then
        poke=1
      fi
    fi
    # 7) 注视不熄屏：变暗前 LEAD 秒注入一次，重置息屏计时
    if [ "$attn" = "1" ] && [ $((now - last_poke)) -ge "$dim_lead" ]; then
      poke=1
    fi
  else
    if [ "$absent_since" = "0" ] || [ "$state" = "0" ]; then absent_since=$now; fi
    absent_for=$((now - absent_since))

    if [ "$gaze" = "1" ]; then
      # 8) 人走锁屏：先变暗（DIM_AT 秒），再黑屏（AWAY 秒）
      if [ "$pre_dim" = "0" ] && [ "$absent_for" -ge "$DIM_AT" ]; then
        orig_b=$b
        dim_b=$((bm * DIM_PCT / 100))
        if [ "$dim_b" -ge "$orig_b" ]; then dim_b=$((orig_b / 4)); fi
        if [ "$dim_b" -lt 1 ]; then dim_b=1; fi
        echo "$dim_b" > "$BL/brightness" 2>/dev/null
        pre_dim=1
      elif [ "$pre_dim" = "1" ] && [ "$absent_for" -lt "$AWAY" ]; then
        # 防系统自动亮度把预警变暗覆盖回去
        if [ "$b" -ne "$dim_b" ]; then
          echo "$dim_b" > "$BL/brightness" 2>/dev/null
        fi
      fi

      if [ "$absent_for" -ge "$AWAY" ]; then
        pre_dim=0
        input keyevent KEYCODE_SLEEP 2>/dev/null
        absent_since=$now
        last_present=0
      fi
    else
      if [ "$pre_dim" = "1" ]; then restore_bright; fi
      # 9) 刚离开：GRACE 秒内继续保亮（仅人走锁屏关闭时）
      if [ "$last_present" != "0" ] && [ $((now - last_present)) -le "$GRACE" ]; then
        if [ "$attn" = "1" ] || [ "$near" = "1" ]; then
          if [ $((now - last_poke)) -ge "$dim_lead" ]; then
            poke=1
          fi
        fi
      fi
    fi
  fi

  if [ "$poke" = "1" ]; then
    input motionevent DOWN "$POKE_X" "$POKE_Y" 2>/dev/null
    input motionevent CANCEL "$POKE_X" "$POKE_Y" 2>/dev/null
    last_poke=$now
  fi

  sleep 1
done
