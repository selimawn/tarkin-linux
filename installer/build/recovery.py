"""Prepare immutable recovery partitions and verify their stock dm-verity pairing."""
import hashlib
import json
from pathlib import Path
import re
import subprocess as sp
import sys
import tempfile

import skywalker as cros

image = Path(sys.argv[1])
payload = Path('/w/installer/payload')
layout = cros.partitions(243204096, cros.linux_bounds(243204096, 32)[0])
files = {}


def run(*args):
    return sp.check_output(args, text=True, stderr=sp.STDOUT)


def extract(n, tmp):
    target = tmp / f'part-{n}'
    _, _, sectors, kind, label, _ = layout[n-1]
    def field(flag):
        return run('cgpt', 'show', '-i', str(n), '-'+flag, image).strip()
    if field('l') != label or field('t').lower() != kind or int(field('s')) != sectors:
        raise ValueError(f'Skywalker: unexpected partition {n}')
    sp.run(['dd', 'if='+str(image), 'of='+str(target), 'iflag=skip_bytes,count_bytes',
            'bs=4M', 'conv=sparse', 'skip='+str(int(field('b'))*512), 'count='+str(sectors*512), 'status=none'], check=True)
    if target.stat().st_size != sectors*512:
        raise ValueError('Truncated recovery partition')
    return target


def check_kernel(path, required_flags):
    output = run('futility', 'vbutil_kernel', '--verify', path)
    if 'Body verification succeeded' not in output or required_flags not in output:
        raise ValueError('Unexpected kernel flags or invalid body')
    return output.split('Config:')[-1]


with tempfile.TemporaryDirectory(dir='.') as work:
    tmp = Path(work)
    kernel = extract(4, tmp)
    config = check_kernel(kernel, '!DEV DEV !REC !MINIOS')
    if 'payload=PARTUUID=%U/PARTNROFF=1' not in config:
        raise ValueError('Unexpected root device')
    root = extract(3, tmp)
    offset = int(re.search(r'hashstart=(\d+)', config)[1])*512
    salt = re.search(r'salt=([0-9a-f]+)', config)[1]
    digest = re.search(r'alg=sha256 root_hexdigest=([0-9a-f]{64})', config)[1]
    sp.run(['veritysetup', 'verify', '--no-superblock', '--format=0', '--hash=sha256',
            f'--data-blocks={offset//4096}', f'--hash-offset={offset}', '--salt='+salt,
            root, root, digest], check=True)
    print('PASS Skywalker KERN-B + ROOT-A (dm-verity)', flush=True)
    version = run('debugfs', '-R', 'cat /etc/lsb-release', root)
    if 'CHROMEOS_RELEASE_BOARD=skywalker-signed-mp-v15keys' not in version:
        raise ValueError('Wrong board')
    cfg = run('debugfs', '-R', 'cat /usr/share/chromeos-config/yaml/config.yaml', root)
    models = json.loads(cfg[cfg.index('{'):])['chromeos']['configs']
    if not any(model.get('name') == 'tarkin' and model['identity'].get('sku-id') == 4101
               and model['disk-layout'].get('default-key-stateful') is True for model in models):
        raise ValueError('Unexpected Tarkin STATE layout')
    mini = extract(9, tmp)
    check_kernel(mini, '!DEV DEV REC MINIOS')
    # Both MiniOS copies in this recovery are byte-identical. Never guess a
    # recovery key version or read the Chromebook firmware to select one.
    sp.run(['cmp', mini, extract(10, tmp)], check=True)
    existing = {3: root, 4: kernel, 9: mini}
    for n in cros.SOURCES:
        source = existing.get(n) or extract(n, tmp)
        name = cros.archive(n)
        with source.open('rb') as f:
            files[name] = {'bytes': source.stat().st_size, 'raw': hashlib.file_digest(f, 'sha256').hexdigest()}
        sp.run(['zstd','-f','-T3','-3',source,'-o',payload/name],check=True)
        print('PASS', name, flush=True)

(payload/'recovery.json').write_text(json.dumps({'version': cros.VERSION, 'files': files}, sort_keys=True))
