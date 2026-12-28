#!/system/bin/sh
# customize.sh — 安装期平台校验 + 后台包/亮度原始状态快照

[ -z "$MODPATH" ] && MODPATH=${0%/*}
command -v ui_print >/dev/null 2>&1 || ui_print() { echo "$1"; }
command -v abort   >/dev/null 2>&1 || abort() { ui_print "! $1"; rm -rf "$MODPATH"; exit 1; }

ui_print " "
ui_print "========================================"
MOD_NAME=$(grep -m1 '^name=' "$MODPATH/module.prop" 2>/dev/null | cut -d= -f2-)
MOD_VER=$(grep -m1 '^version=' "$MODPATH/module.prop" 2>/dev/null | cut -d= -f2-)
ui_print "  ${MOD_NAME:-Y900 13 澎湃4移植版 综合修复} ${MOD_VER:-v2.0}"
ui_print "  Legion Y900 13 / TB522FU (sun) / HyperOS4 port"
ui_print "========================================"
ui_print " "

PLATFORM=$(getprop ro.board.platform)
BUILD=$(getprop ro.build.display.id)
SDK=$(getprop ro.build.version.sdk)
ui_print "- 平台: $PLATFORM  版本: $BUILD  SDK: $SDK"
if [ "$PLATFORM" != "sun" ]; then
  abort "设备平台不匹配：仅适用于 Y900 13 (sun / SM8750)，当前 '$PLATFORM'，已中止"
fi

ui_print "- [1/5] 电池容量 12700mAh RRO（本机已内置同指纹，校验）"
ui_print "- [2/5] HDR 亮度滑条 sdrHdrRatioMap 52 点平滑曲线（3 份 displayconfig）"
ui_print "- [3/5] 杜比视界 P7.6 / C2（本机 c2.dolby.vision.dec.so 原生支持 profile 7）"
ui_print "- [4/5] 开机亮度锁定 40%(102/255) + 杜比全景声三档调音 + 关闭 Dolby HT 崩溃路径（修复抖音/B站无声卡顿）"
ui_print "- [+] 开机锁定横屏（修复重启后变竖屏，卸载自动还原）"
ui_print "- [+] 66W 快充恢复（放行 charging sysfs SELinux + 启用快充开关 + 关闭游戏慢充/限流）"
ui_print "- [+] 后台耗电记录（logs/drain.log 每 5 分钟自动采样 + logs/power_history.log 每 10s 电源采样）"
ui_print "- [+] WebUI 控制台（webroot/index.html：实时充电功率 / 后台耗电统计 / 快捷配置联动）"
ui_print "- [+] AON 注视功能修复 v2.0（完整并入，修复 UID 漂移与 5 秒压暗/10 秒误熄屏）"

# 账号页/云服务/查找设备已拆分至独立模块 Y900_AccountCloud_Fix，本模块不再改动这些包

# 快照：外部状态文件（模块目录卸载时会被删，故放 /data/adb）
EXT_STATE="/data/adb/.y900_h4_fix.state"
if [ ! -f "$EXT_STATE" ]; then
  {
    echo "# snapshot_version=2"
    echo "# captured=$(date '+%F %T')"
    for pkg in com.miui.analytics; do
      u0=$(dumpsys package "$pkg" 2>/dev/null | grep -m1 'User 0:')
      if [ -n "$u0" ]; then
        en=$(printf '%s\n' "$u0" | sed -n 's/.*enabled=\([0-9]*\).*/\1/p')
        hi=$(printf '%s\n' "$u0" | sed -n 's/.*hidden=\([a-z]*\).*/\1/p')
        su=$(printf '%s\n' "$u0" | sed -n 's/.*suspended=\([a-z]*\).*/\1/p')
        echo "pkg:${pkg}:enabled=${en:-0}:hidden=${hi:-false}:suspended=${su:-false}"
      else
        echo "pkg:${pkg}:not_installed"
      fi
    done
    echo "set:screen_brightness_mode=$(settings get system screen_brightness_mode 2>/dev/null)"
    echo "set:screen_brightness=$(settings get system screen_brightness 2>/dev/null)"
    echo "set:screen_auto_brightness_adj=$(settings get system screen_auto_brightness_adj 2>/dev/null)"
    echo "set:dim_screen=$(settings get system dim_screen 2>/dev/null)"
    echo "set:accelerometer_rotation=$(settings get system accelerometer_rotation 2>/dev/null)"
    echo "set:user_rotation=$(settings get system user_rotation 2>/dev/null)"
    echo "set:key_fast_charge_enabled=$(settings get secure key_fast_charge_enabled 2>/dev/null)"
    echo "set:fast_charger_mode=$(settings get secure fast_charger_mode 2>/dev/null)"
    echo "set:phone_is_fast_charge=$(settings get secure phone_is_fast_charge 2>/dev/null)"
    echo "prop:persist.sys.game_slow_charge=$(getprop persist.sys.game_slow_charge 2>/dev/null)"
  } > "$EXT_STATE"
  ui_print "- 已记录亮度、方向与快充原始状态到 $EXT_STATE"
else
  ui_print "- 复用已有原始状态快照 $EXT_STATE"
  # 升级兼容：旧快照无 rotation 项则补写（记录出厂自动旋转 1 / 竖屏 0）
  grep -q '^set:accelerometer_rotation=' "$EXT_STATE" || echo "set:accelerometer_rotation=1" >> "$EXT_STATE"
  grep -q '^set:user_rotation=' "$EXT_STATE" || echo "set:user_rotation=0" >> "$EXT_STATE"
  grep -q '^set:screen_brightness=' "$EXT_STATE" || echo "set:screen_brightness=128" >> "$EXT_STATE"
fi
grep -q '^set:key_fast_charge_enabled=' "$EXT_STATE" || echo "set:key_fast_charge_enabled=null" >> "$EXT_STATE"
grep -q '^set:fast_charger_mode=' "$EXT_STATE" || echo "set:fast_charger_mode=null" >> "$EXT_STATE"
grep -q '^set:phone_is_fast_charge=' "$EXT_STATE" || echo "set:phone_is_fast_charge=null" >> "$EXT_STATE"
grep -q '^prop:persist.sys.game_slow_charge=' "$EXT_STATE" || echo "prop:persist.sys.game_slow_charge=1" >> "$EXT_STATE"

# 默认杜比调音预设 boost2（与 v3.8 默认一致）
[ -f "$MODPATH/preset.current" ] || echo "boost2" > "$MODPATH/preset.current"

chmod 0755 "$MODPATH/service.sh" "$MODPATH/post-fs-data.sh" "$MODPATH/action.sh" \
           "$MODPATH/uninstall.sh" "$MODPATH/tools/verify.sh" "$MODPATH/tools/set_preset.sh" \
           "$MODPATH/tools/drain_log.sh" "$MODPATH/tools/verify_aon.sh" \
           "$MODPATH/tools/webui_power.sh" "$MODPATH/tools/webui_drain.sh" \
           "$MODPATH/bin/aon_common.sh" "$MODPATH/bin/aon_watch.sh" 2>/dev/null

ui_print " "
ui_print "========================================"
ui_print "- 安装完成，请完整重启生效"
ui_print "  管理器模块卡片 → WebUI：打开实时功率 / 耗电统计 / 快捷配置控制台"
ui_print "  管理器点「执行」: 循环切换 boot40/bright/balanced/stock 亮度档"
ui_print "  su -c 'sh /data/adb/modules/y900_hyperos4_fix/action.sh power' 查看实时充电功率"
ui_print "  su -c 'sh /data/adb/modules/y900_hyperos4_fix/action.sh preset boost' 切换杜比预设"
ui_print "  su -c 'sh /data/adb/modules/y900_hyperos4_fix/tools/verify.sh' 一键诊断"
ui_print "========================================"
ui_print " "
