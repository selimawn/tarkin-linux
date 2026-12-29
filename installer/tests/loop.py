"""Integration test inside a disposable privileged ARM64 builder. No physical target."""
import json
import os
import re
import sys
import tempfile
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, '/work/installer/src')
import storage as s

s.PAYLOAD = Path('/w/installer/payload')
run = s.command


created = set()


def sync_nodes(disk):
    # The container has no udev daemon. Create nodes only for our own loop.
    for path in (Path('/sys/class/block')/disk.name).glob(disk.name+'p*'):
        node = Path('/dev')/path.name
        major, minor = (path/'dev').read_text().strip().split(':')
        if node in created:
            node.unlink(missing_ok=True)
        if not node.exists():
            created.add(node)
            run('mknod', node, 'b', major, minor)
        assert node.stat().st_rdev == os.makedev(int(major), int(minor))


def test(mode, distro, gib=16):
    with tempfile.TemporaryDirectory(dir='/w/installer') as td:
        file = Path(td)/'test.img'
        sectors = 243204096 if mode == 'fresh' else 36*s.GIB
        with file.open('xb') as f:
            f.truncate(sectors*512)
        disk = Path(run('losetup', '-Pf', '--show', file))
        assert re.fullmatch('/dev/loop[0-9]+', str(disk))
        assert Path('/sys/block', disk.name, 'loop/backing_file').read_text().strip() == str(file)
        try:
            def cmd(*args, **kw):
                if args[0] == 'udevadm':
                    sync_nodes(disk)
                    return ''
                if args[0] == 'tarkin-boot':
                    return run('sh', script, args[1])
                return run(*args, **kw)
            original = None
            if mode == 'fresh':
                # The original Chromebook has 14 slots, including RWFW-A/B.
                run('cgpt','create',disk)
                run('cgpt','boot','-p',disk)
                for n, start, size, kind, label, _ in s.cros.partitions(sectors,242941904):
                    run('cgpt','add','-i',str(n),'-b',str(start),'-s',str(size),
                        '-t',kind,'-l',label,disk)
                run('cgpt','add','-i','2','-P','2','-S','1',disk)
                run('blockdev','--rereadpt',disk)
                sync_nodes(disk)
            if mode != 'erase':
                script = Path(td)/'switch'
                body = Path('/work/installer/src/tarkin-boot').read_text()
                body = body.replace('disk=/dev/mmcblk0', 'disk='+str(disk))
                script.write_text(body[:body.index('[ -b "$disk"')] + body[body.index('field()'):])
            p = s.plan(mode, sectors, original, gib)
            print('PLAN', p, flush=True)
            data = json.loads((s.PAYLOAD/'catalog.json').read_text())
            if mode == 'fresh':
                data[distro]['chromeos'] = json.loads((s.PAYLOAD/'recovery.json').read_text())['files']
            passwd = run('openssl','passwd','-6','-stdin',stdin=os.urandom(16).hex()+'\n')
            def report(msg, pct):
                if pct == 100: print(msg, flush=True)
            with patch.object(s,'command',cmd):
                s.deploy(disk,p,original,distro,data[distro],passwd,False,report)
            if mode == 'fresh':
                assert run('blkid','-p','-s','LABEL','-o','value',s.part(disk,1)) == 'H-STATE'
                assert run('blkid','-p','-s','LABEL','-o','value',s.part(disk,11)) == 'H-CROS-METADATA'
                assert run('cgpt','show','-i','15','-P',disk) == '0'
                assert run('cgpt','show','-i','2','-P',disk) == '2'
                with s.mounted(s.part(disk,1)) as path:
                    assert (path/'.developer_mode').exists() and (path/'.install_completed').exists()
                    (path/'sentinel').write_text('kept')
                with s.mounted(s.part(disk,17)) as path:
                    (path/'old-linux').touch()
                with s.mounted(s.part(disk,16)) as path:
                    (path/'old-data').touch()
                original = s.table(disk)
                repair = s.plan('repair', sectors, original)
                with patch.object(s,'command',cmd):
                    s.deploy(disk,repair,original,distro,data[distro],passwd,False,report)
                before = original['partitions']
                after = s.table(disk)['partitions']
                assert before[:14] == after[:14]
                with s.mounted(s.part(disk,1)) as path:
                    assert (path/'sentinel').read_text() == 'kept'
                for n, deleted in [(16, 'old-data'), (17, 'old-linux')]:
                    with s.mounted(s.part(disk,n)) as path:
                        assert not (path/deleted).exists()
                assert run('blockdev','--getsz',s.part(disk,1)) == str(gib*s.GIB-s.cros.MINIOS_SIZE-s.cros.STATE_START)
            if mode != 'erase':
                for action, expected in [('once','15  essais=1  confirmé=0'),
                                         ('status','15  essais=1  confirmé=0'),
                                         ('linux','15  essais=0  confirmé=1'),
                                         ('chromeos','0  essais=0  confirmé=0')]:
                    output = run('sh',script,action)
                    assert 'tarkin-kern  priorité='+expected in output, output
                assert int(run('cgpt','show','-i','2','-P',disk)) > int(run('cgpt','show','-i','4','-P',disk))
                if mode == 'fresh':
                    for n in ('13','14'):
                        assert run('cgpt','show','-i',n,'-t',disk).lower() == s.cros.RWFW
            s.healthy(disk)
            with s.mounted(s.part(disk,p.slot+2)) as root:
                helper = 'opt/tarkin/tarkin-boot' if distro == 'nixos' else 'usr/local/sbin/tarkin-boot'
                assert (root/helper).read_bytes() == Path('/work/installer/src/tarkin-boot').read_bytes()
                if distro == 'nixos':
                    assert (root/'etc/tarkin-password.hash').read_text().strip() == passwd
                else:
                    assert ('tarkin:'+passwd+':') in (root/'etc/shadow').read_text()
            print('PASS',mode,distro,gib, flush=True)
        finally:
            run('losetup','-d',disk)
            for node in created:
                node.unlink(missing_ok=True)
            created.clear()


if __name__ == '__main__':
    test('fresh','debian',32)
    test('fresh','nixos',64)
    test('erase','nixos')
    test('erase','ubuntu')
