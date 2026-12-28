#!/system/bin/sh
# set_preset.sh — 切换调音预设(需 root)
#   用法: su -c 'sh /data/adb/modules/y900_hyperos4_fix/tools/set_preset.sh boost2'
MODDIR=${0%/*}

dap_pids() {
  # 扫 /proc/*/cmdline，不依赖 ps -o ARGS（部分环境取不到完整类名，会误判"没在跑"）
  for _d in /proc/[0-9]*; do
    [ -r "$_d/cmdline" ] || continue
    if tr '\0' ' ' < "$_d/cmdline" 2>/dev/null | grep -q 'com\.y900\.dolbyhook\.Main'; then
      echo "${_d#/proc/}"
    fi
  done
}
MODDIR=${MODDIR%/tools}
TARGET="/vendor/etc/dolby/dax-default.xml"
DLOG="$MODDIR/logs/dap-daemon.log"

case "$1" in
  stock|boost|boost2) SEL="$1" ;;
  *) echo "用法: su -c 'sh $0 stock|boost|boost2'（三选一，不要带管道符）"; exit 1 ;;
esac

SRC="$MODDIR/presets/$SEL.xml"
DST="$MODDIR/files/dax-default.xml"
[ -f "$SRC" ] || { echo "错误: 缺少预设文件 $SRC"; exit 1; }
[ -f "$TARGET" ] || { echo "错误: 系统不存在 $TARGET"; exit 1; }

# 1. 写入模块内目标文件并设置权限与 SELinux 标签
mkdir -p "${DST%/*}" "$MODDIR/logs"
cp -f "$SRC" "$DST" || { echo "错误: 写入 $DST 失败"; exit 1; }
chmod 0644 "$DST" || { echo "错误: chmod $DST 失败"; exit 1; }
chcon u:object_r:vendor_configs_file:s0 "$DST" 2>/dev/null || restorecon -F "$DST" 2>/dev/null

# 2. 先清理已有 bind mount（避免重复堆叠），再重新挂载
u=0
while [ $u -lt 10 ]; do
  umount "$TARGET" 2>/dev/null || break
  u=$((u + 1))
done

if ! mount -o bind "$DST" "$TARGET"; then
  echo "错误: mount -o bind 失败"
  exit 1
fi
chmod 0644 "$TARGET" 2>/dev/null
chcon u:object_r:vendor_configs_file:s0 "$TARGET" 2>/dev/null

# 3. 校验实际可见文件哈希
SRC_SHA=$(sha256sum "$SRC" 2>/dev/null | cut -d' ' -f1)
TGT_SHA=$(sha256sum "$TARGET" 2>/dev/null | cut -d' ' -f1)
if [ -z "$TGT_SHA" ] || [ "$SRC_SHA" != "$TGT_SHA" ]; then
  echo "错误: 挂载后校验失败 (src=$SRC_SHA, target=$TGT_SHA)"
  exit 1
fi

# 文件替换与校验均通过后再更新当前预设标记
echo "$SEL" > "$MODDIR/preset.current"
echo "已替换调音文件: $SEL"
echo "sha256=$TGT_SHA"

# 4. 重载 DMS 以重新加载调音（不重启 audioserver、不拉起 dap.dex hook：
#    本机 libaudioflinger 的 EffectDapController::setParam 空指针会在 hook
#    反射 enable 时反复弄崩 audioserver，导致抖音/B站无声与卡顿）
echo "清理残留 DAP hook 并重载 dms-hal 以重新加载调音..."
for _p in $(dap_pids); do kill -9 "$_p" 2>/dev/null; done
if [ -n "$(getprop init.svc.dms-hal 2>/dev/null)" ]; then
  setprop ctl.restart dms-hal || killall vendor.dolby.dms.service 2>/dev/null
else
  killall vendor.dolby.dms.service 2>/dev/null
fi
sleep 2

echo "已选预设: $(cat "$MODDIR/preset.current" 2>/dev/null)"
echo "调音文件 sha256=$TGT_SHA"
echo "提示: 调音文件已替换成功。杜比全景声的启用只能由系统界面驱动，请到"
echo "      设置 → 声音与振动 → 音效，切到「原声」再切回「杜比全景声」即可生效。"
echo "      本次刻意不启动旧版 dap.dex hook（已知会弄崩 audioserver 造成无声/卡顿）。"
exit 0
