#!/system/bin/sh
# drain_log.sh — 后台耗电快照（追加写入 logs/drain.log，可手动或由 service.sh 每 5 分钟调用）
# 数据来源：tools/webui_drain.sh（dumpsys power/batterystats/jobscheduler + 10s 电源采样趋势）
MODDIR=${0%/*}
MODDIR=${MODDIR%/*}
LOGS="$MODDIR/logs"
LOG="$LOGS/drain.log"
mkdir -p "$LOGS"
[ -f "$LOG" ] && [ "$(wc -c < "$LOG" 2>/dev/null || echo 0)" -gt 131072 ] && \
  tail -n 120 "$LOG" > "$LOG.tmp" && mv -f "$LOG.tmp" "$LOG"

D=$(sh "$MODDIR/tools/webui_drain.sh" 2>/dev/null)
P=$(sh "$MODDIR/tools/webui_power.sh" 2>/dev/null)

g() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -1; }
ms2s() { awk -v ms="${1:-0}" 'BEGIN { printf "%.1fs", ms / 1000.0 }'; }
field() { printf '%s\n' "$1" | cut -d'|' -f"$2"; }

# 先取值，避免在双引号内嵌套多层 $(...)，兼容 Android mksh
SCREEN_L=$(g "$P" SCREEN_LABEL); SCREEN_R=$(g "$P" SCREEN)
CAP=$(g "$P" BATT_CAPACITY); ST_L=$(g "$P" BATT_STATUS_LABEL); BPW=$(g "$P" BATT_POWER_W)
UT_L=$(g "$P" USB_TYPE_LABEL); UT_R=$(g "$P" USB_REAL_TYPE); UPW=$(g "$P" USB_POWER_W)
UV=$(g "$P" USB_VOLTAGE_V); UI=$(g "$P" USB_CURRENT_A); UIL=$(g "$P" USB_ILIMIT_A); UCM=$(g "$P" USB_CMAX_A)
DS=$(g "$D" DRAIN_SAMPLES); DSPAN=$(g "$D" DRAIN_SPAN_S); DPH=$(g "$D" DRAIN_PCT_PER_H); DMO=$(g "$D" DRAIN_MAH_PER_H); ABP=$(g "$D" AVG_BATT_POWER_W)
FDU=$(g "$D" FD_UID); FDP=$(g "$D" FD_PROC); FDJ=$(g "$D" FD_JOBS)
FDW=$(ms2s "$(g "$D" FD_WAKE_MS)"); FDR=$(ms2s "$(g "$D" FD_RUN_MS)"); FDM=$(ms2s "$(g "$D" FD_JOB_MS)")
WLC=$(g "$D" WL_ACTIVE)

{
  echo "=== $(date '+%F %T') 后台耗电快照 ==="
  echo "  屏幕: $SCREEN_L ($SCREEN_R) | 电量: $CAP% | 状态: $ST_L | 电池功率: ${BPW}W"
  echo "  适配器: $UT_L ($UT_R) 输入 ${UPW}W / ${UV}V ${UI}A | 限流 ${UIL}A / 最大 ${UCM}A"
  echo "  耗电趋势(最近10分钟, 采样 $DS 个/跨度 ${DSPAN}s): ${DPH}%/h, ${DMO}mAh/h, 平均电池功率 ${ABP}W"
  echo "  查找设备($FDU): proc=$FDP jobs=$FDJ wake=$FDW run=$FDR job=$FDM"
  echo "  活跃唤醒锁 $WLC 条:"
  i=1
  while :; do
    line=$(printf '%s\n' "$D" | sed -n "s/^WL_ACTIVE_${i}=//p" | head -1)
    [ -z "$line" ] && break
    nm=$(field "$line" 1); ag=$(field "$line" 2); ow=$(field "$line" 3)
    ags=$(ms2s "$ag")
    echo "    - $nm (持锁 $ags, 归属 $ow)"
    i=$((i + 1))
    [ "$i" -gt 8 ] && break
  done
  echo "  Top 累计唤醒锁 (batterystats):"
  i=1
  while :; do
    line=$(printf '%s\n' "$D" | sed -n "s/^TOP_WL_${i}=//p" | head -1)
    [ -z "$line" ] && break
    nm=$(field "$line" 1); uid=$(field "$line" 2); ms=$(field "$line" 3)
    dur=$(ms2s "$ms")
    echo "    $i. $nm (uid $uid) $dur"
    i=$((i + 1))
    [ "$i" -gt 6 ] && break
  done
  echo "  Top 耗电 UID (batterystats):"
  i=1
  while :; do
    line=$(printf '%s\n' "$D" | sed -n "s/^TOP_UID_${i}=//p" | head -1)
    [ -z "$line" ] && break
    uid=$(field "$line" 1); nm=$(field "$line" 2); ms=$(field "$line" 3); rms=$(field "$line" 5)
    wk=$(ms2s "$ms"); rn=$(ms2s "$rms")
    echo "    $i. $nm (uid $uid) wake=$wk run=$rn"
    i=$((i + 1))
    [ "$i" -gt 6 ] && break
  done
  echo "  Top 作业包 (jobscheduler):"
  i=1
  while :; do
    line=$(printf '%s\n' "$D" | sed -n "s/^TOP_JOB_${i}=//p" | head -1)
    [ -z "$line" ] && break
    pk=$(field "$line" 1); ct=$(field "$line" 2)
    echo "    $i. $pk: $ct 个"
    i=$((i + 1))
    [ "$i" -gt 5 ] && break
  done
} >> "$LOG" 2>&1
