"""Build Y900_HyperOS4_Fix v3.10 SukiSU Nova zip (KernelSU module spec) with Unix permissions.

用法：python build/build_zip.py
输入：../module（模块源码，与 Release zip 逐字节同源）
输出：../dist/Y900_HyperOS4_Fix_<version>_SukiSU_Nova.zip
"""
import os, re, zipfile, stat

HERE = os.path.dirname(os.path.abspath(__file__))
MOD = os.path.join(HERE, '..', 'module')
DIST = os.path.join(HERE, '..', 'dist')
os.makedirs(DIST, exist_ok=True)

_ver = re.search(r'^version=(\S+)', open(os.path.join(MOD, 'module.prop'), encoding='utf-8').read(), re.M).group(1)
OUT = os.path.join(DIST, f'Y900_HyperOS4_Fix_{_ver}_SukiSU_Nova.zip')

TEXT_EXT = ('.sh', '.prop', '.rule', '.profile', '.txt', '.html')

rows = []
for root, dirs, files in os.walk(MOD):
    dirs.sort()
    for f in sorted(files):
        full = os.path.join(root, f)
        rel = os.path.relpath(full, MOD).replace(os.sep, '/')
        mode = 0o755 if (f.endswith('.sh') or rel == 'module.prop') else 0o644
        rows.append((rel, mode, full))

rows.sort(key=lambda x: x[0])

with zipfile.ZipFile(OUT, 'w', zipfile.ZIP_DEFLATED, compresslevel=6) as z:
    for rel, mode, full in rows:
        data = open(full, 'rb').read()
        if rel.endswith(TEXT_EXT):
            data = data.replace(b'\r\n', b'\n')
        zi = zipfile.ZipInfo(rel)
        zi.compress_type = zipfile.ZIP_DEFLATED
        zi.external_attr = (stat.S_IFREG | mode) << 16
        zi.create_system = 3
        z.writestr(zi, data)
        print(f'{mode:04o} {rel:36s} {len(data)}')

with zipfile.ZipFile(OUT) as z:
    bad = z.testzip()
    assert bad is None, bad
    names = z.namelist()
    assert 'webroot/index.html' in names and 'charge.profile' in names, 'missing webroot/charge.profile'
    prop = z.read('module.prop').decode('utf-8')
    assert 'author=7-Shadow' in prop and re.search(r'^version=v[\d.]+$', prop, re.M) and re.search(r'^versionCode=\d+$', prop, re.M), prop
    svc = z.read('service.sh').decode('utf-8')
    assert 'charge_target()' in svc and 'thermal_zone71' in svc and 'charge.target' in svc, 'missing thermal guard'
    act = z.read('action.sh').decode('utf-8')
    assert 'charge cool|balanced|full' in act and 'charge.target' in act, 'missing action charge'
    idx = z.read('webroot/index.html').decode('utf-8')
    assert 'data-cmd="charge cool"' in idx and 'PORT_TEMP_C' in idx, 'missing webui charge/thermal'
    assert 'tools/screen_state.sh' in names and 'screen_on' in svc, 'missing screen-off standby guard'
    aw = z.read('bin/aon_watch.sh').decode('utf-8')
    assert 'screen_on' in aw, 'missing aon_watch screen guard'
    for n in ('bin/sys_aon_watch.sh','bin/sys_rotfx_watch.sh'):
        assert n in names, n
    pfd = z.read('post-fs-data.sh').decode('utf-8')
    assert 'bind_sys_watchers' in pfd and 'tb522fu_rotfx_watch.sh' in pfd and 'tb522fu_aon_watch.sh' in pfd, 'missing syswatch bind'
    assert 'bin/aon_watch\\.sh' in svc, 'missing fixed watcher detection'
    assert 'sleep 3' in z.read('bin/sys_rotfx_watch.sh').decode('utf-8'), 'rotfx off-sleep missing'
    saw = z.read('bin/sys_aon_watch.sh').decode('utf-8')
    assert 'sleep 2' in saw and 'prev_state=0' in saw, 'sys_aon off fast path missing'
    assert 'pgrep -f' in svc and '/proc/[0-9]*' not in svc.split('任务 C')[1].split('任务 D')[0], 'kill_hook still scans /proc'
    sup = z.read('bin/aon_watch.sh').decode('utf-8')
    assert 'pidof aon_daemon.bin' in sup and 'paused' in sup, 'supervisor pause missing'
    aw2 = sup
    offblk = aw2.split('if [ "$_on" = "0" ]')[1].split('continue')[0]
    assert 'settings' not in offblk and 'getprop' not in offblk, 'off-screen path still forks settings/getprop every tick'
    assert 'tick % 12' in aw2 and 'check_init' in aw2, 'gaze/init throttle missing'
    assert aw2.count('settings get') == 1, 'duplicate settings get'
    print('WROTE', OUT, os.path.getsize(OUT), 'files=', len(rows), 'testzip=OK')
