#!/system/bin/sh
# webui_drain.sh — 后台耗电统计（供 WebUI 轮询 / drain_log.sh / 诊断复用）
# 统计口径：
#   1) 唤醒锁：dumpsys power 当前持锁 + dumpsys batterystats "All partial wake locks" 累计时长
#   2) 耗电主体：dumpsys batterystats 每 UID 的 TOTAL wake / Total running / Job 执行时长
#   3) 作业：dumpsys jobscheduler 按包名统计待执行/运行中作业数
#   4) 趋势：logs/power_history.log（service.sh 每 10s 采样）最近 10 分钟电量/电荷变化
# 输出 KEY=VALUE，列表项用 | 分隔
MODDIR=${0%/*}
MODDIR=${MODDIR%/*}
LOGS="$MODDIR/logs"
HIST="$LOGS/power_history.log"
FD="com.xiaomi.finddevice"
TS=$(date +%s)

# ---------- 基础环境 ----------
PROFILE=$(cat "$MODDIR/brightness.profile" 2>/dev/null | tr -d ' \r\n'); [ -n "$PROFILE" ] || PROFILE=boot40
PRESET=$(cat "$MODDIR/preset.current" 2>/dev/null | tr -d ' \r\n'); [ -n "$PRESET" ] || PRESET=boost2
CHARGE_PROFILE=$(cat "$MODDIR/charge.profile" 2>/dev/null | tr -d ' \r\n'); [ -n "$CHARGE_PROFILE" ] || CHARGE_PROFILE=cool
CHARGE_TARGET=$(cat "$MODDIR/charge.target" 2>/dev/null | tr -d ' \r\n')
PORT_TEMP=$(cat /sys/class/thermal/thermal_zone71/temp 2>/dev/null | tr -d ' \r\n')
case "$PORT_TEMP" in ''|*[!0-9]*) PORT_TEMP=0 ;; esac
GAZE=$(settings get secure gaze_lock_screen_setting 2>/dev/null | tr -d ' \r\n')
case "$GAZE" in 0|1) : ;; *) GAZE=0 ;; esac
ACCEL=$(settings get system accelerometer_rotation 2>/dev/null | tr -d ' \r\n')
case "$ACCEL" in 0|1) : ;; *) ACCEL=1 ;; esac
BAT=/sys/class/power_supply/battery
CAP=$(cat "$BAT/capacity" 2>/dev/null | tr -d ' \r\n')
STATUS=$(cat "$BAT/status" 2>/dev/null | tr -d ' \r\n')
CHARGE_UAH=$(cat "$BAT/charge_counter" 2>/dev/null | tr -d ' \r\n')
SCREEN=$(dumpsys power 2>/dev/null | sed -n 's/.*mWakefulness=\([A-Za-z]*\).*/\1/p' | head -1)
[ -n "$SCREEN" ] || SCREEN=Unknown
FD_UID=$(awk '$1=="'"$FD"'"{print $2; exit}' /data/system/packages.list 2>/dev/null)
[ -n "$FD_UID" ] || FD_UID=6110

echo "TS=$TS"
echo "PROFILE=$PROFILE"
echo "PRESET=$PRESET"
echo "CHARGE_PROFILE=$CHARGE_PROFILE"
echo "CHARGE_TARGET_UA=${CHARGE_TARGET:-0}"
echo "PORT_TEMP_C=$(awk -v v="$PORT_TEMP" 'BEGIN{printf "%.1f", v/1000}')"
echo "GAZE_LOCK=$GAZE"
echo "ROTATION_LOCK=$([ "$ACCEL" = "0" ] && echo 1 || echo 0)"
echo "BATT_CAPACITY=${CAP:-0}"
echo "BATT_STATUS=${STATUS:-Unknown}"
echo "BATT_CHARGE_MAH=$(( ${CHARGE_UAH:-0} / 1000 ))"
echo "SCREEN=$SCREEN"
echo "FD_UID=$FD_UID"

# ---------- 耗电趋势（最近 10 分钟采样） ----------
if [ -f "$HIST" ]; then
  awk -v now="$TS" '
  BEGIN { win = 600; capacity_mah = 12700 }
  {
    n = split($0, a, ",")
    if (n < 12) next
    t = a[1] + 0
    if (t <= 0 || now - t > win || t > now + 60) next
    if (first == 0) { first = t; cap0 = a[2] + 0; ch0 = a[3] + 0 }
    last = t; cap1 = a[2] + 0; ch1 = a[3] + 0
    cnt++
    sbp += (a[4] / 1000000.0) * (a[5] / 1000000.0)
    sv  += a[4] / 1000000.0
    sup += (a[7] / 1000000.0) * (a[8] / 1000000.0)
  }
  END {
    span = last - first
    if (cnt >= 2 && span > 30) {
      avg_bp = sbp / cnt
      avg_v = sv / cnt
      # 主口径：由 10s 采样平均电池功率折算电流/百分比（平滑、不受电量 1% 量化与库仑计噪声影响）
      mah = (avg_v > 0) ? avg_bp / avg_v * 1000.0 : 0
      pct = mah / capacity_mah * 100.0
      # 辅口径：电量百分比/电荷计数器直接差值，仅供对照
      hist_pct = (cap1 - cap0) * 3600.0 / span
      hist_mah = (ch1 - ch0) / 1000.0 * 3600.0 / span
      printf "DRAIN_SAMPLES=%d\nDRAIN_SPAN_S=%d\n", cnt, span
      printf "DRAIN_PCT_PER_H=%.2f\n", pct
      printf "DRAIN_MAH_PER_H=%.0f\n", mah
      printf "HIST_PCT_PER_H=%.2f\nHIST_MAH_PER_H=%.0f\n", hist_pct, hist_mah
      printf "AVG_BATT_POWER_W=%.2f\nAVG_USB_POWER_W=%.2f\n", avg_bp, sup / cnt
    } else {
      printf "DRAIN_SAMPLES=%d\nDRAIN_SPAN_S=%d\nDRAIN_PCT_PER_H=0\nDRAIN_MAH_PER_H=0\nHIST_PCT_PER_H=0\nHIST_MAH_PER_H=0\nAVG_BATT_POWER_W=0\nAVG_USB_POWER_W=0\n", cnt, span
    }
  }' "$HIST"
else
  echo "DRAIN_SAMPLES=0"
  echo "DRAIN_SPAN_S=0"
  echo "DRAIN_PCT_PER_H=0"
  echo "DRAIN_MAH_PER_H=0"
  echo "HIST_PCT_PER_H=0"
  echo "HIST_MAH_PER_H=0"
  echo "AVG_BATT_POWER_W=0"
  echo "AVG_USB_POWER_W=0"
fi

# ---------- 当前活跃唤醒锁（dumpsys power） ----------
dumpsys power 2>/dev/null | awk '
function dur2ms(str,   s, ms, v) {
  s = str; ms = 0
  if (match(s, /[0-9]+ms/)) { v = substr(s, RSTART, RLENGTH - 2); ms += v + 0; s = substr(s, 1, RSTART - 1) " " substr(s, RSTART + RLENGTH) }
  if (match(s, /[0-9]+h/))  { v = substr(s, RSTART, RLENGTH - 1); ms += v * 3600000; s = substr(s, 1, RSTART - 1) " " substr(s, RSTART + RLENGTH) }
  if (match(s, /[0-9]+m/))  { v = substr(s, RSTART, RLENGTH - 1); ms += v * 60000;   s = substr(s, 1, RSTART - 1) " " substr(s, RSTART + RLENGTH) }
  if (match(s, /[0-9]+s/))  { v = substr(s, RSTART, RLENGTH - 1); ms += v * 1000 }
  return ms
}
BEGIN { q = sprintf("%c", 39) }
/^Wake Locks: size=/ { inwl = 1; next }
/^Suspend Blockers:/ { inwl = 0 }
inwl && /WAKE_LOCK/ {
  i1 = index($0, q)
  if (i1 == 0) next
  i2 = index(substr($0, i1 + 1), q)
  if (i2 == 0) next
  name = substr($0, i1 + 1, i2 - 1)
  acq = ""
  if (match($0, /ACQ=-[^ ]+/)) acq = substr($0, RSTART + 5, RLENGTH - 5)
  age = dur2ms(acq)
  owner = ""
  if (match($0, /pkg=[^ ]+/)) owner = substr($0, RSTART + 4, RLENGTH - 4)
  else if (match($0, /ws=WorkSource\{[^}]*\}/)) owner = substr($0, RSTART + 14, RLENGTH - 15)
  cnt++
  printf "WL_ACTIVE_%d=%s|%d|%s\n", cnt, name, age, owner
}
END { printf "WL_ACTIVE=%d\n", cnt + 0 }'

# ---------- batterystats：累计唤醒锁 Top + 每 UID 耗电主体 ----------
dumpsys batterystats 2>/dev/null | awk -v fduid="$FD_UID" '
function dur2ms(str,   s, ms, v) {
  s = str; ms = 0
  if (match(s, /[0-9]+ms/)) { v = substr(s, RSTART, RLENGTH - 2); ms += v + 0; s = substr(s, 1, RSTART - 1) " " substr(s, RSTART + RLENGTH) }
  if (match(s, /[0-9]+h/))  { v = substr(s, RSTART, RLENGTH - 1); ms += v * 3600000; s = substr(s, 1, RSTART - 1) " " substr(s, RSTART + RLENGTH) }
  if (match(s, /[0-9]+m/))  { v = substr(s, RSTART, RLENGTH - 1); ms += v * 60000;   s = substr(s, 1, RSTART - 1) " " substr(s, RSTART + RLENGTH) }
  if (match(s, /[0-9]+s/))  { v = substr(s, RSTART, RLENGTH - 1); ms += v * 1000 }
  return ms
}
BEGIN {
  while ((getline line < "/data/system/packages.list") > 0) {
    split(line, p, " ")
    if (p[2] != "") pkg_of[p[2]] = p[1]
  }
  close("/data/system/packages.list")
}
/^  All partial wake locks:/ { inall = 1; next }
inall {
  if ($0 ~ /^  Wake lock /) {
    s = $0
    sub(/^  Wake lock /, "", s)
    split(s, f, " ")
    uid = f[1]
    rest = substr(s, length(uid) + 2)
    if (match(rest, /: [0-9][^()]*\(/)) {
      nm = substr(rest, 1, RSTART - 1)
      ds = substr(rest, RSTART + 2, RLENGTH - 3)
      sub(/[ ]+$/, "", ds)
      ms = dur2ms(ds)
      k = uid "|" nm
      if (!(k in wlms)) { wlkeys[++wlk] = k }
      wlms[k] += ms
    }
    next
  }
  inall = 0
}
/^  [0-9]+:$/ {
  cur = $0; sub(/^  /, "", cur); sub(/:$/, "", cur); next
}
/^  [A-Za-z]/ { cur = "" }
cur != "" {
  if ($0 ~ /^    TOTAL wake:/) {
    s = $0
    sub(/^    TOTAL wake: /, "", s)
    na = split(s, arr, ", ")
    for (i = 1; i <= na; i++) {
      if (arr[i] ~ /blamed partial$/) {
        v = arr[i]; sub(/ blamed partial$/, "", v); wake_blamed[cur] += dur2ms(v)
      } else if (arr[i] ~ /actual partial$/) {
        v = arr[i]; sub(/ actual partial$/, "", v); wake_actual[cur] += dur2ms(v)
      }
    }
  } else if ($0 ~ /^    Total running:/) {
    s = $0; sub(/^    Total running: /, "", s); sub(/[ ]+$/, "", s)
    runms[cur] += dur2ms(s)
  } else if ($0 ~ /^    Total cpu time:/) {
    s = $0; sub(/^    Total cpu time: u=/, "", s)
    if (match(s, / s=/)) {
      cpums[cur] += dur2ms(substr(s, 1, RSTART - 1)) + dur2ms(substr(s, RSTART + 3))
    } else {
      cpums[cur] += dur2ms(s)
    }
  } else if ($0 ~ /^    Job /) {
    s = $0
    if (match(s, /: [0-9]/)) {
      rest = substr(s, RSTART + 2)
      if (match(rest, / realtime/)) jobms[cur] += dur2ms(substr(rest, 1, RSTART - 1))
    }
  }
}
END {
  # Top 10 累计唤醒锁
  for (i = 1; i <= wlk; i++) {
    best = 0; bi = 0
    for (j = 1; j <= wlk; j++) {
      k = wlkeys[j]
      if (!(k in used) && wlms[k] > best) { best = wlms[k]; bi = j }
    }
    if (bi == 0 || best <= 0) break
    k = wlkeys[bi]; used[k] = 1
    split(k, kk, "|")
    n++
    printf "TOP_WL_%d=%s|%s|%d\n", n, kk[2], kk[1], best
  }
  printf "TOP_WL=%d\n", n + 0

  # Top 8 耗电 UID（按 actual partial wake 时长）
  for (u in wake_actual) { ukeys[++uk] = u }
  for (i = 1; i <= uk; i++) {
    best = 0; bi = 0
    for (j = 1; j <= uk; j++) {
      u = ukeys[j]
      val = wake_actual[u] + 0
      if (!(u in uused) && val > best) { best = val; bi = j }
    }
    if (bi == 0) break
    u = ukeys[bi]; uused[u] = 1
    n2++
    nm = (u in pkg_of) ? pkg_of[u] : "uid:" u
    printf "TOP_UID_%d=%s|%s|%d|%d|%d|%d\n", n2, u, nm, wake_actual[u] + 0, wake_blamed[u] + 0, runms[u] + 0, cpums[u] + 0
  }
  printf "TOP_UID=%d\n", n2 + 0

  printf "FD_WAKE_MS=%d\n", wake_actual[fduid] + 0
  printf "FD_RUN_MS=%d\n", runms[fduid] + 0
  printf "FD_JOB_MS=%d\n", jobms[fduid] + 0
}'

# ---------- 作业按包统计（dumpsys jobscheduler） ----------
dumpsys jobscheduler 2>/dev/null | awk '
/^    Source: uid=/ {
  if (match($0, /pkg=[^ ]+/)) {
    p = substr($0, RSTART + 4, RLENGTH - 4)
    c[p]++
  }
}
END {
  for (p in c) keys[++k] = p
  for (i = 1; i <= k; i++) {
    if (i > 6) break
    best = 0; bi = 0
    for (j = 1; j <= k; j++) {
      p = keys[j]
      if (!(p in used) && c[p] > best) { best = c[p]; bi = j }
    }
    if (bi == 0) break
    p = keys[bi]; used[p] = 1
    n++
    printf "TOP_JOB_%d=%s|%d\n", n, p, best
  }
  printf "TOP_JOB=%d\n", n + 0
  printf "FD_JOBS=%d\n", c["com.xiaomi.finddevice"] + 0
}'

# ---------- 查找设备进程状态 ----------
FD_PROC=$(pidof "$FD" 2>/dev/null | awk '{print $1}')
[ -n "$FD_PROC" ] || FD_PROC="-"
echo "FD_PROC=$FD_PROC"
