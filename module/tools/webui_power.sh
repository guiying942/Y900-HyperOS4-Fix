#!/system/bin/sh
# webui_power.sh — 实时电源/充电快照（纯 sysfs + 一次 dumpsys power，供 WebUI 1s 轮询）
# 输出 KEY=VALUE，键值均为纯文本，便于 WebUI 直接解析
MODDIR=${0%/*}
MODDIR=${MODDIR%/*}
BAT=/sys/class/power_supply/battery
USB=/sys/class/power_supply/usb

rd() { cat "$1" 2>/dev/null | tr -d ' \r\n'; }
num() { case "$1" in ''|*[!0-9-]*) echo 0 ;; *) echo "$1" ;; esac; }

CAP=$(num "$(rd "$BAT/capacity")")
STATUS=$(rd "$BAT/status"); [ -n "$STATUS" ] || STATUS=Unknown
TEMP_RAW=$(num "$(rd "$BAT/temp")")
VBAT_UV=$(num "$(rd "$BAT/voltage_now")")
IBAT_UA=$(num "$(rd "$BAT/current_now")")
CHARGE_UAH=$(num "$(rd "$BAT/charge_counter")")
USB_ONLINE=$(num "$(rd "$USB/online")")
USB_TYPE=$(rd "$USB/real_type"); [ -n "$USB_TYPE" ] || USB_TYPE=Unknown
VUSB_UV=$(num "$(rd "$USB/voltage_now")")
IUSB_UA=$(num "$(rd "$USB/current_now")")
ILIMIT_UA=$(num "$(rd "$USB/input_current_limit")")
CMAX_UA=$(num "$(rd "$USB/current_max")")
VMAX_UV=$(num "$(rd "$USB/voltage_max")")
SCREEN=$(dumpsys power 2>/dev/null | sed -n 's/.*mWakefulness=\([A-Za-z]*\).*/\1/p' | head -1)
[ -n "$SCREEN" ] || SCREEN=Unknown

case "$USB_TYPE" in
  PD_PPS) TYPE_LABEL="PD PPS 快充" ;;
  PD) TYPE_LABEL="PD 快充" ;;
  USB_DCP) TYPE_LABEL="USB DCP 快充" ;;
  USB_HVDCP|USB_HVDCP_3|USB_HVDCP_3P5) TYPE_LABEL="QC 快充" ;;
  USB_PD_DRP) TYPE_LABEL="USB PD DRP" ;;
  CDP) TYPE_LABEL="USB CDP" ;;
  SDP) TYPE_LABEL="电脑 USB (SDP)" ;;
  Unknown|"") TYPE_LABEL="未连接/未知" ;;
  *) TYPE_LABEL="$USB_TYPE" ;;
esac

case "$STATUS" in
  Charging) STATUS_LABEL="充电中" ;;
  Discharging) STATUS_LABEL="放电中" ;;
  Full) STATUS_LABEL="已充满" ;;
  Not\ charging) STATUS_LABEL="未充电" ;;
  *) STATUS_LABEL="$STATUS" ;;
esac

case "$SCREEN" in
  Awake) SCREEN_LABEL="亮屏" ;;
  Asleep) SCREEN_LABEL="熄屏" ;;
  Dozing) SCREEN_LABEL="Doze" ;;
  *) SCREEN_LABEL="$SCREEN" ;;
esac

awk -v ts="$(date +%s)" -v cap="$CAP" -v status="$STATUS" -v slabel="$STATUS_LABEL" \
    -v temp="$TEMP_RAW" -v vbat="$VBAT_UV" -v ibat="$IBAT_UA" -v charge="$CHARGE_UAH" \
    -v online="$USB_ONLINE" -v utype="$USB_TYPE" -v ulabel="$TYPE_LABEL" \
    -v vusb="$VUSB_UV" -v iusb="$IUSB_UA" -v ilimit="$ILIMIT_UA" -v cmax="$CMAX_UA" -v vmax="$VMAX_UV" \
    -v screen="$SCREEN" -v sclabel="$SCREEN_LABEL" '
BEGIN {
  vbat_v = vbat / 1000000.0
  ibat_a = ibat / 1000000.0
  # 本机 current_now 符号随充放电状态偶有翻转，按 status 统一：
  # 充电/已满 -> 电流为正（流入电池）；放电 -> 电流为负
  if (status == "Charging" || status == "Full") { if (ibat_a < 0) ibat_a = -ibat_a }
  else if (status == "Discharging") { if (ibat_a > 0) ibat_a = -ibat_a }
  bpow = vbat_v * ibat_a
  vusb_v = vusb / 1000000.0
  iusb_a = iusb / 1000000.0
  upow = (online == 1) ? vusb_v * iusb_a : 0
  ilim_a = ilimit / 1000000.0
  cmax_a = cmax / 1000000.0
  iusb_raw = iusb_a
  upow_raw = upow
  ilim_raw = ilim_a
  unreliable = 0
  ilim_shadow = 0
  # 移植侧 PPS 实测：usb/current_now 与 usb/input_current_limit 可能是软件影子值
  # （PowerKeeper 周期写 200000uA，PD PHY 实际按 APDO 供电，电池可达 50~60W），
  # 若电池充电功率远大于该节点算出的"适配器输入"，用电池功率/0.92 估算真实输入并打标。
  if (online == 1 && (status == "Charging" || status == "Full") && bpow > 15 && upow < bpow * 0.5) {
    unreliable = 1
    upow = bpow / 0.92
    iusb_a = (vusb_v > 1) ? upow / vusb_v : iusb_a
  }
  if (online == 1 && (status == "Charging" || status == "Full") && bpow > 15 && ilim_a < 1.5 && cmax_a > 1.5) {
    ilim_shadow = 1
    ilim_a = cmax_a
  }
  printf "TS=%s\n", ts
  printf "BATT_CAPACITY=%s\n", cap
  printf "BATT_STATUS=%s\n", status
  printf "BATT_STATUS_LABEL=%s\n", slabel
  printf "BATT_TEMP_C=%.1f\n", temp / 10.0
  printf "BATT_VOLTAGE_V=%.3f\n", vbat_v
  printf "BATT_CURRENT_A=%.3f\n", ibat_a
  printf "BATT_POWER_W=%.2f\n", bpow
  printf "BATT_CHARGE_MAH=%.0f\n", charge / 1000.0
  printf "USB_ONLINE=%s\n", online
  printf "USB_REAL_TYPE=%s\n", utype
  printf "USB_TYPE_LABEL=%s\n", ulabel
  printf "USB_VOLTAGE_V=%.3f\n", vusb_v
  printf "USB_CURRENT_A=%.3f\n", iusb_a
  printf "USB_POWER_W=%.2f\n", upow
  printf "USB_ILIMIT_A=%.3f\n", ilim_a
  printf "USB_CMAX_A=%.3f\n", cmax_a
  printf "USB_VMAX_V=%.2f\n", vmax / 1000000.0
  printf "USB_RAW_CURRENT_A=%.3f\n", iusb_raw
  printf "USB_RAW_POWER_W=%.2f\n", upow_raw
  printf "USB_ILIMIT_RAW_A=%.3f\n", ilim_raw
  printf "USB_NODE_UNRELIABLE=%d\n", unreliable
  printf "USB_ILIMIT_SHADOW=%d\n", ilim_shadow
  printf "SCREEN=%s\n", screen
  printf "SCREEN_LABEL=%s\n", sclabel
}'
