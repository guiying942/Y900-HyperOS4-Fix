#!/system/bin/sh
B=/data/adb/ksu/bin/busybox
HP=/data/adb/modules/y900_hyperos4_fix
Z=/data/local/tmp/hyper_v310.zip

kill_match() {
  for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    c=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)
    case "$c" in *"$1"*) kill "${p#/proc/}" 2>/dev/null ;; esac
  done
}

# 清理历史误建的异常模块目录（如 y900_hyperos4_fix\r，仅含空 logs 目录）
for d in /data/adb/modules/y900_hyperos4_fix*; do
  [ "$d" = "/data/adb/modules/y900_hyperos4_fix" ] && continue
  echo "removing stray: $(printf %s "$d" | od -An -c | tr -d "\n")"
  rm -rf "$d"
done
kill_match "/data/adb/modules/y900_hyperos4_fix"
sleep 1
$B unzip -o -q "$Z" -d "$HP"
for f in "$HP"/*.sh "$HP"/tools/*.sh "$HP"/bin/*.sh; do [ -f "$f" ] && chmod 0755 "$f"; done

for pair in \
  "$HP/bin/sys_aon_watch.sh:/system_ext/bin/tb522fu_aon_watch.sh" \
  "$HP/bin/sys_rotfx_watch.sh:/system_ext/bin/tb522fu_rotfx_watch.sh"; do
  src="${pair%%:*}"; dst="${pair#*:}"
  mountpoint "$dst" >/dev/null 2>&1 && umount "$dst" 2>/dev/null
  if mount -o bind "$src" "$dst" 2>/dev/null; then echo "rebound $dst"; else echo "BIND FAIL $dst"; fi
done

kill_match "/system_ext/bin/tb522fu_aon_watch.sh"
kill_match "/system_ext/bin/tb522fu_rotfx_watch.sh"
sleep 2
setsid $B sh "$HP/service.sh" </dev/null >/dev/null 2>&1 &
sleep 3

echo "=== version ==="
grep -E "^(version|versionCode)=" "$HP/module.prop" | tr '\n' ' '; echo
echo "=== bound heads ==="
sed -n 2p /system_ext/bin/tb522fu_aon_watch.sh
sed -n 2p /system_ext/bin/tb522fu_rotfx_watch.sh
echo "=== procs ==="
ps -A -o PID,ETIME,ARGS 2>/dev/null | grep -E "aon_watch|rotfx_watch|aon_daemon|y900_hyperos4_fix" | grep -v grep
