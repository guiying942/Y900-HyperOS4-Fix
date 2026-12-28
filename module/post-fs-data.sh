#!/system/bin/sh
# post-fs-data.sh — 五项完整适配的早期挂载阶段（各项独立容错，互不阻塞）
#   1) 杜比全景声 dax-default.xml（boost2 调音，与本机 stock 同源）
#   2) HDR 面板 sdrHdrRatioMap（本机 52 点平滑曲线，覆盖 3 份 displayconfig）
#   3) 电池 RRO + 亮度曲线改值：仅校验记录（本机已内置同指纹，不重复挂载）
MODDIR=${0%/*}
mkdir -p "$MODDIR/logs"
LOG="$MODDIR/logs/post-fs-data.log"
[ -f "$LOG" ] && [ "$(wc -c < "$LOG" 2>/dev/null || echo 0)" -gt 131072 ] && \
  tail -n 200 "$LOG" > "$LOG.tmp" && mv -f "$LOG.tmp" "$LOG"

log() { echo "[$(date '+%F %T')] $*" >> "$LOG"; }
log "=== post-fs-data start ==="
[ -f "$MODDIR/disable" ] && { log "disable marker present -> skip"; exit 0; }

sha() { sha256sum "$1" 2>/dev/null | awk '{print $1}'; }

###############################################################################
# 1) 杜比全景声：/vendor/etc/dolby/dax-default.xml
#    本机 stock SHA=dbbc298f... 与 v3.8 stock.xml 仅差末尾换行，调音完全同源。
#    白名单内任一原版/预设允许挂载；避免覆盖第三方已改调音。
###############################################################################
mount_dolby_atmos() {
  local SRC="$MODDIR/files/dax-default.xml" DST="/vendor/etc/dolby/dax-default.xml"
  local SRC_SHA DST_SHA
  [ -f "$SRC" ] || { log "[dolby] src missing -> skip"; return 1; }
  [ -f "$DST" ] || { log "[dolby] dst missing -> skip"; return 1; }
  SRC_SHA=$(sha "$SRC"); DST_SHA=$(sha "$DST")

  case "$DST_SHA" in
    "$SRC_SHA")
      log "[dolby] already active (boost2)"; return 0 ;;
    dbbc298f890bf928e42c569c358cd4e1b3460deaf245af6a93ee76d1c9da324b|\
    a1d7812d61e9da54c35ea3764823e61d5392ec43fc4cfb9cd2379c7873e0c0b2|\
    260294654b99ecc9993a3ec4c2871eedec7e13517ec151bd5bfc2fab0c14001f|\
    43b58a04bae73c96fca95c6a5f82c4d4f1cdd51f9201d3c8f977afa3da587fe7)
      ;;
    *)
      log "[dolby] unexpected target sha=$DST_SHA -> skip (protect 3rd-party tuning)"; return 1 ;;
  esac

  chcon u:object_r:vendor_configs_file:s0 "$SRC" 2>>"$LOG"
  mountpoint "$DST" >/dev/null 2>&1 && umount "$DST" 2>>"$LOG"
  if mount -o bind "$SRC" "$DST" 2>>"$LOG"; then
    chcon u:object_r:vendor_configs_file:s0 "$DST" 2>>"$LOG"
    log "[dolby] OK bound boost2 sha=$SRC_SHA"
  else
    log "[dolby] bind FAILED"; return 1
  fi
  [ "$(sha "$DST")" = "$SRC_SHA" ] && log "[dolby] verify OK" || log "[dolby] verify FAILED"
}

###############################################################################
# 2) HDR 面板曲线：本机 displayconfig 3 份同内容，sdrHdrRatioMap 原仅 2 点
#    (2.000,8.000)/(500.000,1.5) 导致 HDR 滑条 50% 后失效。
#    按本机 screenBrightnessMap 的 52 个 nits 点，1:1 套用 v3.8 调校的
#    hdrRatio 曲线（0.2289/1.4000 -> 782.4283/1.0000）。
#    仅在目标为原始 2 点曲线时挂载；已挂载本曲线则跳过；sha 不符则保护跳过。
###############################################################################
mount_hdr_panel() {
  local SRC="$MODDIR/files/panel_config.xml"
  local SRC_SHA STOCK_SHA=3de895bff7aeb30f1740954caebe782f6c2a9ff59bb33dbff64e5fd3fe0c524d
  local PANEL
  [ -f "$SRC" ] || { log "[hdr-panel] src missing -> skip"; return 1; }
  SRC_SHA=$(sha "$SRC")
  # 校验载荷曲线完整（52 点 + 起止点）
  [ "$(grep -c '<sdrNits>' "$SRC" 2>/dev/null)" = "52" ] || { log "[hdr-panel] payload curve broken -> skip"; return 1; }
  grep -q '<sdrNits>0.2289</sdrNits>' "$SRC" 2>/dev/null || { log "[hdr-panel] payload head mismatch"; return 1; }
  grep -q '<sdrNits>782.4283</sdrNits>' "$SRC" 2>/dev/null || { log "[hdr-panel] payload tail mismatch"; return 1; }
  chcon u:object_r:vendor_configs_file:s0 "$SRC" 2>>"$LOG"

  for PANEL in \
    /vendor/etc/displayconfig/display_id_4630947039571902850.xml \
    /vendor/etc/displayconfig/display_id_4630947039571902851.xml \
    /vendor/etc/displayconfig/display_id_4630947075271898515.xml; do
    [ -f "$PANEL" ] || { log "[hdr-panel] $PANEL missing"; continue; }
    local CUR
    CUR=$(sha "$PANEL")
    if [ "$CUR" = "$SRC_SHA" ]; then
      log "[hdr-panel] $(basename "$PANEL") already active"
      continue
    fi
    # 只认本机原始 2 点曲线（8.000 / 1.5），避免覆盖其它已改面板
    if [ "$CUR" != "$STOCK_SHA" ] && ! { grep -q '<hdrRatio>8.000</hdrRatio>' "$PANEL" 2>/dev/null && \
        grep -q '<sdrNits>500.000</sdrNits>' "$PANEL" 2>/dev/null; }; then
      log "[hdr-panel] $(basename "$PANEL") unexpected curve sha=$CUR -> skip"
      continue
    fi
    mountpoint "$PANEL" >/dev/null 2>&1 && umount "$PANEL" 2>>"$LOG"
    if mount -o bind "$SRC" "$PANEL" 2>>"$LOG"; then
      chcon u:object_r:vendor_configs_file:s0 "$PANEL" 2>>"$LOG"
      log "[hdr-panel] $(basename "$PANEL") OK"
    else
      log "[hdr-panel] $(basename "$PANEL") bind FAILED"
    fi
  done
}

###############################################################################
# 3) 电池 RRO + 亮度曲线改值：本机已内置同指纹，仅校验记录（不改动 /product）
###############################################################################
check_builtin_rro() {
  local BAP=/product/overlay/BatteryCapOverlay.apk
  local MAP=/product/overlay/MiuiFrameworkResOverlay.apk
  local BEXP=694dc5f5cf62423542bbed84efc730586722ab1cd95433f38843945f8d710d4d
  local MEXP=0fea4e560b5cdf432a739be1959a25e5af13851a51792fb2e7b8b6ca5ee942d0
  local BSHA MSHA
  BSHA=$(sha "$BAP"); MSHA=$(sha "$MAP")
  log "[rro] battery_cap=${BSHA:-missing} expect=$BEXP $([ "$BSHA" = "$BEXP" ] && echo OK || echo DIFF)"
  log "[rro] brightness_curve=${MSHA:-missing} expect=$MEXP $([ "$MSHA" = "$MEXP" ] && echo OK || echo DIFF)"
}

###############################################################################
# 4) 关闭会弄崩 audioserver 的 Dolby HT 动态场景路径（修复抖音/B站无声+卡顿）
#    根因（2026-12-27 实测）：本机 libaudioflinger.so 的
#      AudioFlinger::setDolbyHtEnable -> EffectDapController::setParam
#      在 EffectDapController::mInstance=NULL 时空指针解引用(0x18)崩溃；
#      system_server 的 AbstractSceneOnetrack 在播放视频 App 时下发
#      dolby_effect_enable 触发该路径 -> audioserver 反复 SIGSEGV 重启，
#      表现为第三方视频 App 无声、卡顿、播放异常（浏览器/相册走 AAudio 绕过故正常）。
#    关闭 HT/dynamic scenario 后，DAP effect(id=11) 仍 Enabled;Active，
#    dax-default.xml boost2 调音仍生效，杜比全景声设置照常可用，仅去掉崩溃分支。
###############################################################################
disable_dolby_ht() {
  resetprop -p ro.vendor.audio.adsp.dolbyht false 2>>"$LOG"
  resetprop persist.vendor.audio.dolby.dynamic.scenario false 2>>"$LOG"
  resetprop persist.vendor.audio.effectimplenter "" 2>>"$LOG"
  log "[dolby-ht] adsp.dolbyht=$(getprop ro.vendor.audio.adsp.dolbyht) dynamic=$(getprop persist.vendor.audio.dolby.dynamic.scenario) effectimplenter=$(getprop persist.vendor.audio.effectimplenter)"
}

mount_dolby_atmos
mount_hdr_panel
disable_dolby_ht
check_builtin_rro

###############################################################################
# 5) system_ext 常驻看护替换（合盖/息屏待机优化）
#    ROM 自带 /system_ext/bin/tb522fu_rotfx_watch.sh 每 0.2s 调一次 dumpsys window
#    （息屏/合盖也不停，CPU 无法进入 suspend）；tb522fu_aon_watch.sh 息屏仍每 10s
#    dumpsys power + 每轮多次 fork。两者均为 class late_start，post-fs-data 早于其启动，
#    这里 bind mount 行为等价的息屏静默版（bin/sys_*.sh，随模块更新）。
###############################################################################
bind_sys_watchers() {
  local SRC DST PAIR
  for PAIR in \
    "$MODDIR/bin/sys_aon_watch.sh:/system_ext/bin/tb522fu_aon_watch.sh" \
    "$MODDIR/bin/sys_rotfx_watch.sh:/system_ext/bin/tb522fu_rotfx_watch.sh"; do
    SRC="${PAIR%%:*}"; DST="${PAIR#*:}"
    if [ ! -f "$SRC" ]; then log "[syswatch] src missing: $SRC -> skip"; continue; fi
    if [ ! -f "$DST" ]; then log "[syswatch] dst missing: $DST -> skip"; continue; fi
    chmod 0755 "$SRC" 2>>"$LOG"
    mountpoint "$DST" >/dev/null 2>&1 && umount "$DST" 2>>"$LOG"
    if mount -o bind "$SRC" "$DST" 2>>"$LOG"; then
      log "[syswatch] bound $(basename "$SRC") -> $DST OK"
    else
      log "[syswatch] bind FAILED $DST"
    fi
  done
}

bind_sys_watchers
log "=== post-fs-data end ==="
exit 0
