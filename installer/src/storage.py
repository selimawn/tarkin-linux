"""Plan before confirming. The only production destination is the internal eMMC."""
import contextlib
import dataclasses
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess as sp
import tempfile
import skywalker as cros
from skywalker import GIB, MIB, KERNEL, ROOT as CROS_ROOT

DISK = Path('/dev/mmcblk0')
PAYLOAD = Path('/opt/tarkin/payload')
GUID = '7a2c1f10-7a6b-4e1d-9c1e-74a7b1e2'
HEADER = 192 * MIB
SYSTEMS = ('ubuntu', 'debian', 'nixos')


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def command(*args, stdin=None):
    p = sp.run(args, input=stdin, stdout=sp.PIPE, stderr=sp.PIPE, text=True,
               env={**os.environ, 'LC_ALL': 'C'})
    if p.returncode:
        # Never echo command input or credentials.
        raise RuntimeError(f'{args[0]} ({p.returncode}) : {p.stderr.strip()[-360:]}')
    return p.stdout.strip()


def check_machine():
    cmd = Path('/proc/cmdline').read_text().split()
    require('tarkin.installer=1' in cmd and 'tarkin.media=emmc' not in cmd,
            'Démarrez sur la clé Tarkin Installer avec Ctrl+U.')
    dt = Path('/proc/device-tree')
    compatible = (dt / 'compatible').read_bytes().split(b'\0')
    require(b'google,tarkin' in compatible and b'mediatek,mt8189' in compatible,
            'Machine incompatible. ASUS Tarkin requis.')
    sku = (dt / 'firmware/coreboot/sku-id').read_bytes()
    require(len(sku) == 4 and int.from_bytes(sku, 'big') == 4101, 'SKU différent de 4101.')
    dev = os.stat('/').st_dev
    root = Path(f'/sys/dev/block/{os.major(dev)}:{os.minor(dev)}').resolve(strict=True)
    require(any(re.fullmatch(r'usb\d+', part) for part in root.parts)
            and command('blkid', '-s', 'PARTUUID', '-o', 'value', '/dev/' + root.name) == GUID+'a004'
            and PAYLOAD.stat().st_dev == dev, 'La racine et les images doivent être sur la clé USB.')
    sys = Path('/sys/class/block') / DISK.name
    require(DISK.is_block_device() and not DISK.is_symlink() and 'mmc_host' in sys.resolve().parts
            and (sys/'device/type').read_text().strip() == 'MMC'
            and (sys/'removable').read_text().strip() == '0'
            and (sys/'ro').read_text().strip() == '0'
            and (sys/'queue/logical_block_size').read_text().strip() == '512',
            'eMMC interne absente, protégée ou incompatible.')
    mounted = {line.split()[2] for line in Path('/proc/self/mountinfo').read_text().splitlines()}
    for node in [sys, *sys.glob('mmcblk0p*')]:
        require((node/'dev').read_text().strip() not in mounted and not any((node/'holders').iterdir()),
                'Une partition interne est utilisée.')
    for line in Path('/proc/swaps').read_text().splitlines()[1:]:
        require(line.split()[0].startswith('/dev/zram'), 'Un swap disque est actif.')
    # Also catches active swap, mapped partitions or mounts in another namespace.
    os.close(os.open(DISK, os.O_RDONLY | os.O_EXCL))
    return int((sys/'size').read_text())


def part(disk, n):
    return Path(f'{disk}p{n}')


def table(disk):
    return json.loads(command('sfdisk', '--json', disk))['partitiontable']


def healthy(disk):
    require('No problems found.' in command('sgdisk', '-v', disk),
            'Table GPT incohérente. Intervention manuelle requise.')
    command('sfdisk', '--verify', disk)


@dataclasses.dataclass(frozen=True)
class Plan:
    mode: str
    sectors: int
    start: int
    end: int  # exclusive

    @property
    def slot(self):
        return 1 if self.mode == 'erase' else cros.LINUX_SLOT

    @property
    def root_size(self):
        return self.end - self.start - HEADER

    @property
    def partitions(self):
        chrome = cros.partitions(self.sectors, self.start) if self.mode == 'fresh' else []
        return chrome + [
            (self.slot, self.start, 64*MIB, 'kernel', 'KERN-A' if self.slot == 1 else 'TARKIN-KERN', GUID+'b001'),
            (self.slot+1, self.start+64*MIB, 128*MIB, 'basicdata', 'TARKIN-INV', GUID+'b003'),
            (self.slot+2, self.start+HEADER, self.root_size, 'data', 'TARKIN-ROOT', GUID+'b004'),
        ]


def plan(mode, sectors, layout=None, gib=32):
    require(sectors >= 12*GIB, 'Capacité interne insuffisante.')
    if mode == 'erase':
        return Plan(mode, sectors, MIB, sectors-33)
    if mode == 'fresh':
        require(gib in cros.SIZES, 'Réserve ChromeOS invalide.')
        start, end = cros.linux_bounds(sectors, gib)
        require(end-start >= 12*GIB, 'Moins de 12 Gio resteraient pour Linux.')
        return Plan(mode, sectors, start, end)
    require(mode == 'repair' and layout is not None, 'Mode inconnu.')
    require(layout['label'] == 'gpt' and layout['sectorsize'] == 512
            and layout['unit'] == 'sectors' and layout['lastlba'] == sectors-34,
            'Disposition GPT non prise en charge.')
    disk = layout['device']
    rows = {r['node']: r for r in layout['partitions']}
    kernel, data, root = (rows.get(str(part(disk, n)), {}) for n in (15, 16, 17))
    require(all((kernel, data, root)), 'Double démarrage Tarkin introuvable.')
    result = Plan('repair', sectors, kernel['start'], root['start'] + root['size'])
    require(result.root_size >= 12*GIB-HEADER, 'Taille Linux insuffisante.')
    for n, label, typ in [(1, 'STATE', cros.DATA), (2, 'KERN-A', KERNEL), (3, 'ROOT-A', CROS_ROOT),
                          (4, 'KERN-B', KERNEL), (5, 'ROOT-B', CROS_ROOT)]:
        row = rows.get(str(part(disk, n)), {})
        require(row.get('name') == label and row.get('type', '').lower() == typ,
                'ChromeOS A/B introuvable.')
    validate_linux_rows(disk, result, rows)
    return result


def validate_linux_rows(disk, result, rows):
    kinds = {'kernel': KERNEL, 'basicdata': 'ebd0a0a2-b9e5-4433-87c0-68b6b72699c7', 'data': cros.DATA}
    for n, start, size, kind, label, uid in result.partitions:
        row = rows.get(str(part(disk, n)), {})
        require(row.get('uuid', '').lower() == uid and row.get('type', '').lower() == kinds[kind]
                and row.get('start') == start and row.get('size') == size and row.get('name') == label,
                'Entrée Linux inattendue. Aucune réinstallation.')

def inspect(mode, gib):
    sectors = check_machine()
    if mode in ('fresh', 'repair'):
        require(int((Path('/sys/class/block')/DISK.name/'ext_range').read_text()) > 17,
                'Le noyau ne peut pas exposer les 17 partitions nécessaires.')
    if mode in ('erase', 'fresh'):
        return plan(mode, sectors, gib=gib), None
    healthy(DISK)
    layout = table(DISK)
    result = plan(mode, sectors, layout, gib)
    require(any(command('cgpt', 'show', '-i', str(n), '-S', DISK) == '1'
                and int(command('cgpt', 'show', '-i', str(n), '-P', DISK)) > 0 for n in (2, 4)),
            'Aucun noyau ChromeOS confirmé.')
    return result, layout


def partition(disk, p, original):
    if p.mode in ('erase', 'fresh'):
        command('cgpt', 'create', disk)
        command('cgpt', 'boot', '-p', disk)
    elif p.mode == 'repair':
        require(original is not None and table(disk) == original, 'La table GPT a changé.')
        # Leave ChromeOS bootable if Linux is only partly written.
        command('tarkin-boot', 'chromeos')
        return
    else:
        raise RuntimeError('Mode inconnu.')
    for n, start, size, kind, label, uid in p.partitions:
        command('cgpt', 'add', '-i', str(n), '-b', str(start), '-s', str(size),
                '-t', kind, '-l', label, *(['-u', uid] if uid else []), disk)
    if p.mode == 'fresh':
        command('cgpt', 'add', '-i', '12', '-B', '1', disk)
    command('blockdev', '--rereadpt', disk)
    command('udevadm', 'settle')
    healthy(disk)
    now = table(disk)
    rows = {r['node']: r for r in now['partitions']}
    if p.mode == 'fresh':
        require(len(rows) == 17 and len({r['uuid'] for r in rows.values()}) == 17,
                'Table ChromeOS incomplète ou identifiants en double.')
    for n, start, size, kind, label, uid in p.partitions:
        node = part(disk, n)
        row = rows[str(node)]
        expected = {'kernel': KERNEL, 'basicdata': 'ebd0a0a2-b9e5-4433-87c0-68b6b72699c7',
                    'data': cros.DATA}.get(kind, kind)
        require((not uid or row['uuid'].lower() == uid) and row['type'].lower() == expected
                and row['start'] == start and row['size'] == size
                and row['name'] == label and node.is_block_device()
                and int(command('blockdev', '--getsz', node)) == size
                and int((Path('/sys/class/block') / node.name / 'start').read_text()) == start,
                'Relecture de la géométrie impossible.')


def digest(stream, size, report, label, output=None):
    h = hashlib.sha256()
    remaining = size
    while remaining:
        buf = stream.read(min(4*1024*1024, remaining))
        require(buf, 'Fichier tronqué.')
        if output is not None:
            require(output.write(buf) == len(buf), 'Écriture incomplète.')
        h.update(buf)
        remaining -= len(buf)
        report(label, (size-remaining)*100//size)
    return h.hexdigest()


def verify(system, p, report):
    require(system in SYSTEMS, 'Distribution inconnue.')
    raw = (PAYLOAD/'catalog.json').read_bytes()
    require('tarkin.catalog='+hashlib.sha256(raw).hexdigest() in Path('/proc/cmdline').read_text().split(),
            'Catalogue différent de celui du noyau USB.')
    catalog = json.loads(raw)
    item = {**catalog[system], 'kernel': catalog.get('kernel'), 'release': catalog.get('release')}
    require(0 < item['bytes'] <= p.root_size*512, 'Image trop volumineuse.')
    names = ['kernel.bin', system+'.zst', 'tarkin-boot']
    if p.mode == 'fresh':
        recovery = catalog.get('chromeos', {})
        require(recovery.get('version') == cros.VERSION, 'Récupération Skywalker absente ou incompatible.')
        sizes = {n: size*512 for n, _, size, *_ in p.partitions}
        for src, destinations in cros.SOURCES.items():
            name = cros.archive(src)
            spec = recovery['files'][name]
            require(all(spec['bytes'] == sizes[n] for n in destinations)
                    and re.fullmatch('[a-f0-9]{64}', spec['raw']), 'Partition ChromeOS incompatible.')
            names.append(name)
        item = {**item, 'chromeos': recovery['files']}
    for name in names:
        source = PAYLOAD/name
        require(source.is_file() and not source.is_symlink(), 'Source absente ou invalide.')
        with source.open('rb') as f:
            require(digest(f, source.stat().st_size, report, 'Vérification de '+name) == catalog['sha256'][name],
                    'Image altérée. Recréez la clé USB.')
    require(0 < (PAYLOAD/'kernel.bin').stat().st_size <= 64*1024**2, 'Noyau invalide.')
    return item


def verify_online(files, p, report):
    update = files.update
    require(update.bytes <= p.root_size*512, 'Image GitHub trop volumineuse.')
    for path, size, expected in ((files.kernel, update.kernel_bytes, update.kernel_sha256),
                                 (files.root, update.packed_bytes, update.packed_sha256)):
        require(path.is_file() and not path.is_symlink() and path.stat().st_size == size,
                'Téléchargement incomplet.')
        with path.open('rb') as f:
            require(digest(f, size, report, 'Vérification de '+path.name) == expected,
                    'Téléchargement altéré.')
    with sp.Popen(['zstd', '-dc', files.root], stdout=sp.PIPE, stderr=sp.DEVNULL) as proc:
        raw = digest(proc.stdout, update.bytes, report, 'Vérification du profil décompressé')
        if proc.stdout.read(1):
            proc.kill()
            raise RuntimeError('Profil GitHub décompressé trop volumineux.')
        require(proc.wait() == 0 and raw == update.raw, 'Profil GitHub décompressé invalide.')


def write_image(node, image, item, report, label):
    with sp.Popen(['zstd', '-dc', image], stdout=sp.PIPE, stderr=sp.DEVNULL) as proc:
        with node.open('r+b', buffering=0) as out:
            sha = digest(proc.stdout, item['bytes'], report, 'Écriture · '+label, out)
            os.fsync(out.fileno())
        require(not proc.stdout.read(1) and proc.wait() == 0 and sha == item['raw'],
                'Décompression ou écriture incorrecte.')
    command('blockdev', '--flushbufs', node)
    with node.open('rb') as f:
        require(digest(f, item['bytes'], report, 'Relecture · '+label) == item['raw'],
                'Échec de la relecture. Le noyau reste désactivé.')


def write_root(node, image, item, report):
    write_image(node, image, item, report, 'Linux')
    command('e2fsck', '-fn', node)
    command('resize2fs', node)
    command('e2fsck', '-fn', node)


@contextlib.contextmanager
def mounted(node):
    # Never recursively clean a mount point if unmount fails.
    path = Path(tempfile.mkdtemp(dir='/run'))
    command('mount', '-o', 'nosuid,nodev', node, path)
    try:
        yield path
    finally:
        command('umount', path)
        path.rmdir()


def provision(target, system, password_hash, wifi):
    # Keep the switch in sync even when reusing an existing Linux payload.
    helper = target / ('opt/tarkin/tarkin-boot' if system == 'nixos' else 'usr/local/sbin/tarkin-boot')
    shutil.copyfile(PAYLOAD/'tarkin-boot', helper)
    helper.chmod(0o755)
    if system == 'nixos':
        require((target/'etc/NIXOS').exists(), 'NixOS manquant.')
        out = target/'etc/tarkin-password.hash'
        with os.fdopen(os.open(out, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), 'w') as f:
            f.write(password_hash+'\n')
    else:
        require('PARTUUID='+GUID+'b004 / ' in (target/'etc/fstab').read_text(), 'fstab inattendu.')
        command('chroot', target, 'chpasswd', '-e', stdin='tarkin:'+password_hash+'\n')
    if wifi:
        dest = target/'etc/NetworkManager/system-connections'
        dest.mkdir(parents=True, mode=0o700, exist_ok=True)
        for profile in Path('/etc/NetworkManager/system-connections').glob('*.nmconnection'):
            if stat.S_ISREG(profile.lstat().st_mode):
                shutil.copyfile(profile, dest/profile.name)
                (dest/profile.name).chmod(0o600)


def install_chromeos(disk, files, report):
    # Copy signed partitions unmodified. Keep both kernels at priority zero
    # until both OSes have passed read-back verification.
    for src, destinations in cros.SOURCES.items():
        name = cros.archive(src)
        for n in destinations:
            write_image(part(disk, n), PAYLOAD/name, files[name], report, f'ChromeOS · partition {n}')
    report('Initialisation des données ChromeOS', 0)
    state, metadata = part(disk, 1), part(disk, 11)
    # Fresh installation only. Do not mount, resize or unlock the old STATE.
    for node in (state, metadata):
        command('wipefs', '--all', '--force', node)
    command('mkfs.ext4', '-q', '-F', '-b', '4096', '-O', 'encrypt,verity', '-L', 'H-STATE', state)
    with mounted(state) as target:
        (target/'.developer_mode').touch()
        (target/'.install_completed').touch()
    command('mkfs.ext4', '-q', '-F', '-L', 'H-CROS-METADATA', metadata)
    for node in (state, metadata):
        command('e2fsck', '-fn', node)


def deploy(disk, p, old, system, item, password_hash, wifi, report, online=None):
    if p.mode == 'fresh':
        require('chromeos' in item and old is None, 'Récupération non vérifiée.')
    if online:
        require(online.update.system == system, 'Profil GitHub incompatible.')
        verify_online(online, p, report)
    report('Préparation des partitions', 0)
    partition(disk, p, old)
    if p.mode == 'fresh':
        install_chromeos(disk, item['chromeos'], report)
    kernel, data, root = (part(disk, p.slot+i) for i in range(3))
    if p.mode == 'repair':
        for n, start, size, *_ in p.partitions:
            node = part(disk, n)
            require(node.is_block_device() and int(command('blockdev', '--getsz', node)) == size
                    and int((Path('/sys/class/block') / node.name / 'start').read_text()) == start,
                    'Géométrie Linux inattendue.')
    if online:
        write_root(root, online.root, {'bytes': online.update.bytes, 'raw': online.update.raw}, report)
    else:
        write_root(root, PAYLOAD/(system+'.zst'), item, report)
    report('Configuration du compte et du démarrage', 0)
    with mounted(root) as target:
        provision(target, system, password_hash, wifi)
    command('mkfs.fat', '-F', '32', '-n', 'TARKININV', data)
    with mounted(data) as target:
        shutil.copyfile(PAYLOAD/'tarkin-boot', target/'tarkin-boot')
    blob = (online.kernel if online else PAYLOAD/'kernel.bin').read_bytes()
    with kernel.open('r+b', buffering=0) as f:
        require(f.write(blob) == len(blob), 'Écriture du noyau incomplète.')
        os.fsync(f.fileno())
    command('blockdev', '--flushbufs', kernel)
    with kernel.open('rb') as f:
        require(f.read(len(blob)) == blob, 'Échec de la relecture du noyau.')
    # Only activate after verification. Dual mode uses a single trial boot.
    if p.mode == 'fresh':
        # Give ChromeOS the first boot to finish its own initialisation.
        for n, priority in [(4, 1), (2, 2)]:
            command('cgpt', 'add', '-i', str(n), '-P', str(priority), '-T', '0', '-S', '1', disk)
        command('tarkin-boot', 'status')
    elif p.mode == 'repair':
        command('tarkin-boot', 'once')
    else:
        command('cgpt', 'add', '-i', '1', '-P', '15', '-T', '0', '-S', '1', disk)
    os.sync()
    healthy(disk)
    report('Installation vérifiée', 100)
