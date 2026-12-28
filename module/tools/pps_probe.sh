#!/system/bin/sh
# pps_probe.sh — 只读诊断 Y900 13 / TB522FU 的 PD/PPS 协商与限流节点
# 用法: sh /data/adb/modules/y900_hyperos4_fix/tools/pps_probe.sh
# 不修改任何 sysfs 节点，也不会打断正在进行的充电。

USB=/sys/class/power_supply/usb
BAT=/sys/class/power_supply/battery
QCB=/sys/class/qcom-battery

echo "=== PPS PROBE $(date '+%F %T') ==="
echo "--- MODEL ---"
getprop ro.product.model; getprop ro.product.name; getprop ro.build.display.id
getprop ro.boot.bootloader; getprop ro.hardware

echo "--- USB POWER SUPPLY FILES ---"
ls -la "$USB" 2>/dev/null
echo "--- USB KEY VALUES ---"
for k in online present type real_type status voltage_now voltage_min voltage_max \
         current_now current_max input_current_limit input_current_limit_max \
         charge_type pd_voltage pd_current pps_voltage pps_current; do
  [ -r "$USB/$k" ] || continue
  printf '  %-26s %s' "$k" "$(cat "$USB/$k" 2>/dev/null | tr -d '\r\n')"
  [ -w "$USB/$k" ] && printf '  [writable]' || printf '  [ro]'
  echo
done

echo "--- BATTERY KEY VALUES ---"
for k in status charge_type capacity voltage_now current_now temp health \
         constant_charge_voltage constant_charge_current charge_control_limit \
         charge_control_limit_max input_suspend; do
  [ -r "$BAT/$k" ] || continue
  printf '  %-26s %s' "$k" "$(cat "$BAT/$k" 2>/dev/null | tr -d '\r\n')"
  [ -w "$BAT/$k" ] && printf '  [writable]' || printf '  [ro]'
  echo
done

echo "--- /sys/class/qcom-battery ---"
if [ -d "$QCB" ]; then
  ls -la "$QCB" 2>/dev/null | head -120
  echo "--- qcom-battery KEY VALUES ---"
  for k in pd_verifed pd_verified adapter_svid adapter_id apdo qct pdo2 pps_ptf \
           restrict_chg charge_control_en wired_chg_curr wired_ctrl_limit \
           wired_thermal_remove power_max thermal_mitigation usb_icl_max; do
    [ -r "$QCB/$k" ] || continue
    printf '  %-26s %s' "$k" "$(cat "$QCB/$k" 2>/dev/null | tr -d '\r\n')"
    [ -w "$QCB/$k" ] && printf '  [writable]' || printf '  [ro]'
    echo
  done
else
  echo "  (missing)"
fi

echo "--- OTHER CHARGER/USB-PD CLASS DIRS ---"
ls -d /sys/class/power_supply/* /sys/class/*battery* /sys/class/*charger* /sys/class/Charging_Adapter 2>/dev/null

echo "--- PD DEBUG NODES ---"
for f in /sys/kernel/debug/usb-pdphy/status \
         /sys/kernel/debug/ipc_logging/usb_pd/log \
         /sys/kernel/debug/usb/tcpm*; do
  [ -r "$f" ] || continue
  echo "  == $f"
  tail -n 40 "$f" 2>/dev/null
done

echo "--- DMESG PD/PPS/SMB ---"
dmesg 2>/dev/null | grep -i -E 'pps|pd_policy|pd_verif|usbpd|smb|qcom-battery|chg.*(vbus|icl|pdo|apdo)' | tail -n 60

echo "--- BATTERY SERVICE ---"
dumpsys battery 2>/dev/null | head -35

echo "--- SETTINGS / PROPS ---"
for k in key_fast_charge_enabled fast_charger_mode phone_is_fast_charge; do
  printf '  secure %-26s %s\n' "$k" "$(settings get secure "$k" 2>/dev/null)"
done
getprop | grep -i -E 'charge|slow_charge|pd_|pps|usb.*max' | head -30

echo "=== PROBE DONE ==="
