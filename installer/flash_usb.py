#!/usr/bin/env python3
"""List Tarkin releases, download and verify the USB image, flash and unmount."""

import argparse
import ctypes
from dataclasses import dataclass
import hashlib
import json
import lzma
import os
from pathlib import Path
import plistlib
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

REPO = 'selimawn/tarkin-linux'
IMAGE = 'tarkin-installer.img'
TAG_RE = re.compile(r'tarkin-v([0-9]{1,6})\.([0-9]{1,6})\.([0-9]{1,6})(?:-(alpha|beta)\.([0-9]{1,6}))?')
BLOCK = 4 * 1024**2
IMAGE_BYTES = 6 * 1024**3
PART_RE = re.compile(re.escape(IMAGE) + r'\.xz\.part-([0-9]{2})')
MEDIA_BYTES = 8_000_000_000
SYSTEM_MOUNTS = ('/', '/boot', '/boot/efi', '/home', '/usr', '/var')
MAX_RELEASES_PAGES = 5
MAX_API_BYTES = 4 * 1024 * 1024
RAW_BASE = f'https://api.github.com/repos/{REPO}'


@dataclass(frozen=True)
class Disk:
    name: str
    size: int
    model: str
    identity: tuple
    serial: str = ''


@dataclass(frozen=True)
class Release:
    tag: str
    base_url: str
    prerelease: bool
    published_at: str
    assets: tuple
    recommended: bool = False


def run(*command):
    return subprocess.check_output(command).decode('utf-8-sig')


def fetch(url):
    return urlopen(Request(url, headers={'User-Agent': 'Tarkin-USB', 'Accept-Encoding': 'identity'}), timeout=45)


def small_file(url, limit):
    try:
        with fetch(url) as source:
            data = source.read(limit + 1)
    except HTTPError as error:
        if error.code == 404:
            raise ValueError(f'Ressource introuvable sur GitHub ({error.code}) : {url}') from error
        raise ValueError(f'Erreur HTTP GitHub ({error.code}) pour {url}.') from error
    except URLError as error:
        raise ValueError(f'Impossible de contacter GitHub : {error.reason}') from error
    if len(data) > limit:
        raise ValueError('Réponse GitHub trop volumineuse.')
    return data


def version_key(tag):
    match = TAG_RE.fullmatch(tag)
    if not match:
        raise ValueError(f'Tag Tarkin invalide : {tag}')
    major, minor, patch = int(match[1]), int(match[2]), int(match[3])
    channel = match[4]
    pre_num = int(match[5]) if match[5] is not None else 0
    if channel is None:
        return (major, minor, patch, 1, 0, 0)
    channel_rank = 1 if channel == 'alpha' else 2
    return (major, minor, patch, 0, channel_rank, pre_num)


def has_valid_image_assets(assets):
    names = {asset.get('name') for asset in assets if isinstance(asset, dict)}
    if f'{IMAGE}.sha256' not in names or 'SHA256SUMS' not in names:
        return False
    parts = sorted((asset['name'], asset.get('size', 0)) for asset in assets
                   if isinstance(asset, dict) and PART_RE.fullmatch(asset.get('name', '')))
    return bool(parts) and all(
        name == f'{IMAGE}.xz.part-{i:02d}' and isinstance(size, int) and 0 < size < 2 * 1024**3
        for i, (name, size) in enumerate(parts)
    )


def parse_releases(items):
    valid = []
    seen = set()
    for item in items:
        if not isinstance(item, dict) or item.get('draft'):
            continue
        tag = item.get('tag_name', '')
        if not TAG_RE.fullmatch(tag) or tag in seen:
            continue
        assets = tuple(item.get('assets') or ())
        if not has_valid_image_assets(assets):
            continue
        seen.add(tag)
        valid.append(Release(
            tag=tag,
            base_url=f'https://github.com/{REPO}/releases/download/{tag}/',
            prerelease=bool(item.get('prerelease')),
            published_at=str(item.get('published_at') or '')[:10],
            assets=assets,
        ))
    if not valid:
        raise ValueError('Aucune publication Tarkin contenant une image USB n’a été trouvée.')
    stables = [rel for rel in valid if not rel.prerelease]
    best = max(stables if stables else valid, key=lambda rel: version_key(rel.tag))
    ordered = [Release(
        tag=best.tag,
        base_url=best.base_url,
        prerelease=best.prerelease,
        published_at=best.published_at,
        assets=best.assets,
        recommended=True,
    )]
    others = [rel for rel in valid if rel.tag != best.tag]
    others.sort(key=lambda rel: version_key(rel.tag), reverse=True)
    ordered.extend(others)
    return ordered


def list_releases():
    items = []
    next_url = f'{RAW_BASE}/releases?per_page=100'
    for _ in range(MAX_RELEASES_PAGES):
        if not next_url:
            break
        try:
            with fetch(next_url) as source:
                raw = source.read(MAX_API_BYTES + 1)
                link = source.headers.get('Link', '')
        except HTTPError as error:
            raise ValueError(f'Impossible de lister les publications GitHub (HTTP {error.code}).') from error
        except URLError as error:
            raise ValueError(f'Impossible de contacter GitHub : {error.reason}') from error
        if len(raw) > MAX_API_BYTES:
            raise ValueError('Réponse GitHub trop volumineuse.')
        page = json.loads(raw)
        if not isinstance(page, list):
            raise ValueError('Format de réponse GitHub inattendu.')
        items.extend(page)
        match = re.search(r'<([^>]+)>;\s*rel="next"', link)
        if match and match[1].startswith(f'{RAW_BASE}/releases'):
            next_url = match[1]
        else:
            next_url = None
    return parse_releases(items)


def release_label(release):
    match = TAG_RE.fullmatch(release.tag)
    channel = match[4] if match else None
    if not release.prerelease:
        kind = 'stable — RECOMMANDÉE' if release.recommended else 'stable'
    else:
        name = f'préversion {channel}' if channel else 'préversion'
        kind = f'{name} — RECOMMANDÉE' if release.recommended else name
    return kind


def choose_release(releases, tag=None):
    if tag:
        if not TAG_RE.fullmatch(tag):
            raise ValueError('Tag Tarkin invalide.')
        for release in releases:
            if release.tag == tag:
                return release
        raise ValueError(f'Publication introuvable ou sans image USB : {tag}')
    print('\nPublications disponibles pour Tarkin Linux :')
    width = max(len(rel.tag) for rel in releases)
    for index, release in enumerate(releases, 1):
        date = f'  ({release.published_at})' if release.published_at else ''
        print(f'  {index}. {release.tag:<{width}}  [{release_label(release)}]{date}')
    prompt = f'\nChoisis une version [1-{len(releases)}] (Entrée = 1 recommandée, q = quitter) : '
    while True:
        choice = input(prompt).strip()
        if not choice:
            return releases[0]
        if choice.lower() in ('q', '0'):
            return None
        if re.fullmatch(r'[0-9]{1,3}', choice) and 1 <= int(choice) <= len(releases):
            return releases[int(choice) - 1]
        print('Choix invalide. Indique un numéro de la liste, Entrée ou q.')


def expected_checksum(release):
    checksum = small_file(release.base_url + IMAGE + '.sha256', 256).decode('ascii').strip()
    match = re.fullmatch(r'([a-f0-9]{64})  ' + re.escape(IMAGE), checksum)
    if not match:
        raise ValueError('Empreinte de l’image invalide.')
    return match[1]


class Progress:
    def __init__(self, label, total):
        self.label = label
        self.total = max(total, 1)
        self.interactive = sys.stdout.isatty()
        self.last_pct = -1

    def update(self, done):
        pct = min(100, done * 100 // self.total)
        step = 1 if self.interactive else 25
        if pct == self.last_pct or (pct != 100 and pct // step == self.last_pct // step):
            return
        self.last_pct = pct
        done_mb = done / 10**6
        total_mb = self.total / 10**6
        if self.interactive:
            print(f'\r{self.label} {pct:3d} % ({done_mb:.0f} / {total_mb:.0f} Mo)', end='', flush=True)
        else:
            print(f'{self.label} {pct} % ({done_mb:.0f} / {total_mb:.0f} Mo)', flush=True)

    def finish(self):
        self.update(self.total)
        if self.interactive:
            print(flush=True)


def unpack(release, target, scratch):
    parts = sorted((asset['name'], asset['size']) for asset in release.assets if PART_RE.fullmatch(asset['name']))
    if not parts or any(name != f'{IMAGE}.xz.part-{i:02d}' or not 0 < size < 2 * 1024**3
                        for i, (name, size) in enumerate(parts)):
        raise ValueError('Les parties de l’image sont incomplètes ou invalides.')
    needed = IMAGE_BYTES + sum(size for _, size in parts) + BLOCK
    free = shutil.disk_usage(scratch).free
    if free < needed:
        raise ValueError(
            f'Espace temporaire insuffisant dans {scratch} '
            f'({free / 10**9:.1f} Go libres, {needed / 10**9:.1f} Go requis). '
            'Relance avec --tmp-dir /chemin/avec/espace ou définis TMPDIR.'
        )
    sums = dict((name, digest) for digest, name in re.findall(
        r'^([a-f0-9]{64})  ([A-Za-z0-9._-]+)$',
        small_file(release.base_url + 'SHA256SUMS', 16 * 1024).decode('ascii'),
        re.M,
    ))
    archive = scratch / 'image.xz'
    with archive.open('xb') as combined:
        for name, size in parts:
            if name not in sums:
                raise ValueError(f'Empreinte absente pour {name}.')
            progress = Progress(f'Téléchargement de {name}…', size)
            digest = hashlib.sha256()
            length = 0
            try:
                with fetch(release.base_url + name) as source:
                    for block in iter(lambda: source.read(BLOCK), b''):
                        length += len(block)
                        if length > size:
                            raise ValueError(f'Partie trop volumineuse : {name}.')
                        digest.update(block)
                        combined.write(block)
                        progress.update(length)
            except HTTPError as error:
                raise ValueError(f'Échec du téléchargement de {name} (HTTP {error.code}).') from error
            except URLError as error:
                raise ValueError(f'Échec du téléchargement de {name} : {error.reason}') from error
            progress.finish()
            if length != size or digest.hexdigest() != sums[name]:
                raise ValueError(f'Téléchargement incomplet ou corrompu : {name}.')
    progress = Progress('Décompression de l’image…', IMAGE_BYTES)
    done = 0
    with lzma.open(archive, 'rb') as source, target.open('xb') as output:
        remaining = IMAGE_BYTES
        while remaining:
            block = source.read(min(remaining, BLOCK))
            if not block:
                raise ValueError('Image décompressée trop courte.')
            output.write(block)
            done += len(block)
            remaining -= len(block)
            progress.update(done)
        if source.read(1):
            raise ValueError('Image décompressée trop longue.')
    progress.finish()
    archive.unlink()


def digest_image(source, label=None):
    digest = hashlib.sha256()
    progress = Progress(label, IMAGE_BYTES) if label else None
    done = 0
    remaining = IMAGE_BYTES
    while remaining:
        block = source.read(min(remaining, BLOCK))
        if not block:
            raise ValueError('Image ou lecture USB incomplète.')
        digest.update(block)
        done += len(block)
        remaining -= len(block)
        if progress:
            progress.update(done)
    if progress:
        progress.finish()
    return digest.hexdigest()


def linux_info(name=None):
    command = ['lsblk', '--bytes', '--json', '--paths', '--output',
               'PATH,TYPE,TRAN,SIZE,MODEL,SERIAL,MAJ:MIN,RO,MOUNTPOINTS']
    if name:
        command.extend(['--', name])
    return json.loads(run(*command))['blockdevices']


def has_system_mount(device):
    for mount in (device.get('mountpoints') or []):
        if mount and mount in SYSTEM_MOUNTS:
            return True
    return any(has_system_mount(child) for child in (device.get('children') or []))


def linux_disks():
    result = []
    for d in linux_info():
        if d.get('type') != 'disk' or d.get('tran') != 'usb' or d.get('ro'):
            continue
        if has_system_mount(d):
            continue
        model = (d.get('model') or 'USB').strip()
        serial = (d.get('serial') or '').strip()
        result.append(Disk(d['path'], int(d['size']), model, (d['maj:min'], serial), serial))
    return result


def mac_info(name):
    return plistlib.loads(subprocess.check_output(['diskutil', 'info', '-plist', name]))


def mac_disks():
    names = re.findall(r'^(/dev/disk\d+) \(external, physical\):', run('diskutil', 'list', 'external', 'physical'), re.M)
    result = []
    for name in names:
        d = mac_info(name)
        if (d.get('BusProtocol') == 'USB' and d.get('WholeDisk')
                and not d.get('Internal') and not d.get('ReadOnlyMedia')):
            model = (d.get('MediaName') or 'USB').strip()
            size = int(d.get('TotalSize') or d.get('Size') or 0)
            result.append(Disk(name, size, model, (d.get('DeviceTreePath'),)))
    return result


def powershell(script):
    script = '[Console]::OutputEncoding = [System.Text.Encoding]::UTF8; $ErrorActionPreference="Stop"; ' + script
    return run('powershell.exe', '-NoProfile', '-NonInteractive', '-Command', script)


def windows_disks():
    data = powershell(
        "Get-Disk | Where-Object { $_.BusType -eq 'USB' -and !$_.IsBoot -and !$_.IsSystem "
        "-and !$_.IsReadOnly -and !$_.IsOffline } | "
        'Select-Object Number,Size,FriendlyName,UniqueId,Path,SerialNumber | ConvertTo-Json -Compress'
    )
    disks = json.loads(data) if data.strip() else []
    if isinstance(disks, dict):
        disks = [disks]
    result = []
    for d in disks:
        model = (d.get('FriendlyName') or 'USB').strip()
        serial = (d.get('SerialNumber') or '').strip()
        result.append(Disk(str(d['Number']), int(d['Size']), model,
                           (d.get('UniqueId'), d.get('Path'), serial), serial))
    return result


def format_disk(disk):
    serial = f'  S/N:{disk.serial}' if disk.serial else ''
    return f'{disk.name}  {disk.model}  {disk.size / 10**9:.1f} Go{serial}'


def choose_disk(list_disks):
    while True:
        disks = [d for d in list_disks() if d.size >= MEDIA_BYTES]
        if not disks:
            answer = input(
                '\nAucune clé USB inscriptible de 8 Go minimum détectée.\n'
                'Branche ta clé et appuie sur Entrée pour réessayer (ou q pour quitter) : '
            ).strip()
            if answer.lower() == 'q':
                return None
            continue
        print('\nClés USB détectées :')
        for index, disk in enumerate(disks, 1):
            print(f'  {index}. {format_disk(disk)}')
        choice = input(
            f'\nNuméro de la clé cible [1-{len(disks)}] (r = actualiser, Entrée = annuler) : '
        ).strip()
        if not choice or choice.lower() == 'q':
            return None
        if choice.lower() == 'r':
            continue
        if re.fullmatch(r'[0-9]{1,3}', choice) and 1 <= int(choice) <= len(disks):
            return disks[int(choice) - 1]
        print('Choix invalide. Indique un numéro de la liste, r pour actualiser ou Entrée pour annuler.')


def ask_yes(prompt):
    return input(prompt).strip().lower() in ('o', 'oui')


def confirm_flash(disk, release_tag):
    print(f'\n--- Avertissement 1/3 : EFFACEMENT DÉFINITIF ---')
    print(f'Disque sélectionné : {format_disk(disk)}')
    print(f'Image à écrire     : {release_tag} ({IMAGE_BYTES / 1024**3:.0f} Gio)')
    print('Toutes les partitions et données existantes sur ce disque seront détruites.')
    if not ask_yes('Veux-tu continuer ? [o/N] : '):
        print('Annulé. Aucune donnée n’a été écrite.')
        return False

    print(f'\n--- Avertissement 2/3 : VÉRIFIE LE DISQUE PHYSIQUE ---')
    print(f'Assure-toi que « {disk.model} » ({disk.size / 10**9:.1f} Go) est bien ta clé USB')
    print('et NON un disque externe de sauvegarde ou un SSD interne.')
    if not ask_yes('Confirmes-tu qu’il s’agit du bon disque USB ? [o/N] : '):
        print('Annulé. Aucune donnée n’a été écrite.')
        return False

    print(f'\n--- Avertissement 3/3 : CONFIRMATION FINALE ---')
    phrase = f'EFFACER {disk.name}'
    if input(f'Tape exactement « {phrase} » pour lancer l’écriture : ').strip() != phrase:
        print('Annulé. Aucune donnée n’a été écrite.')
        return False
    return True


def recheck(disk, list_disks):
    if disk not in list_disks():
        raise ValueError('La clé a changé ou n’est plus disponible.')


def eject_linux(disk, sudo):
    for tree in linux_info(disk.name):
        for vol in tree.get('children', []) + [tree]:
            for mount in (vol.get('mountpoints') or []):
                if mount and mount.startswith(('/media/', '/run/media/', '/mnt/')):
                    subprocess.run(sudo + ['umount', '--all-targets', '--', vol['path']], check=False)
    if sudo and shutil.which('udisksctl'):
        if subprocess.run(['udisksctl', 'power-off', '-b', disk.name], check=False,
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
            return True
    if shutil.which('eject'):
        if subprocess.run(sudo + ['eject', disk.name], check=False,
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
            return True
    return False


def flash_unix(disk, list_disks, path, expected):
    sudo = ['sudo'] if os.geteuid() else []
    if sudo:
        subprocess.run(sudo + ['-v'], check=True)
    recheck(disk, list_disks)
    if sys.platform == 'darwin':
        subprocess.run(['diskutil', 'unmountDisk', disk.name], check=True)
        output = disk.name.replace('/dev/disk', '/dev/rdisk', 1)
        block_size = '4m'
    else:
        block_size = '4M'
        output = disk.name
        tree, = linux_info(output)
        children = tree.get('children', [])
        if any(p['type'] != 'part' or p.get('children') for p in children):
            raise ValueError('La clé contient un volume utilisé par un gestionnaire de disques.')
        mounted = [(p['path'], m) for p in children + [tree] for m in (p.get('mountpoints') or []) if m]
        if any(not m.startswith(('/media/', '/run/media/', '/mnt/')) for _, m in mounted):
            raise ValueError('La clé contient un montage système ou monté en dehors de /media et /mnt.')
        for source in dict.fromkeys(source for source, _ in mounted):
            subprocess.run(sudo + ['umount', '--all-targets', '--', source], check=True)
        if any(m for p in linux_info(output) for vol in [p] + p.get('children', []) for m in (vol.get('mountpoints') or [])):
            raise ValueError('Un volume de la clé est toujours monté.')
    recheck(disk, list_disks)
    if path.stat().st_size != IMAGE_BYTES:
        raise ValueError('L’image n’est plus accessible.')
    print('\nÉcriture de la clé USB…', flush=True)
    flags = [] if sys.platform == 'darwin' else ['conv=fsync']
    subprocess.run(sudo + ['dd', f'if={path}', f'of={output}', f'bs={block_size}', 'status=progress'] + flags, check=True)
    subprocess.run(['sync'], check=True)
    recheck(disk, list_disks)
    command = sudo + ['dd', f'if={output}', f'bs={block_size}', f'count={IMAGE_BYTES // BLOCK}']
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as reader:
        actual = digest_image(reader.stdout, 'Vérification de la clé…')
        if reader.wait() or actual != expected:
            raise ValueError('La relecture ne correspond pas à l’image publiée.')
    print('Relecture SHA-256 : OK', flush=True)
    if sys.platform == 'darwin':
        subprocess.run(['diskutil', 'eject', disk.name], check=True)
        print(f'Clé {disk.name} démontée et éjectée.', flush=True)
    else:
        if eject_linux(disk, sudo):
            print(f'Clé {disk.name} démontée et éjectée.', flush=True)
        else:
            print(f'Clé {disk.name} démontée et synchronisée (tu peux la débrancher en toute sécurité).', flush=True)


def windows_partitions(number):
    # The validated disk number is always digits. Prefer volume GUIDs over mutable drive letters.
    script = (
        f"if ((Get-Disk -Number {number}).PartitionStyle -ne 'RAW') {{ "
        f'Get-Partition -DiskNumber {number} -ErrorAction SilentlyContinue | ForEach-Object {{ '
        "$_.AccessPaths | Where-Object { $_ -like '\\\\?\\Volume{*}\\' } | Select-Object -First 1; "
        "if ($_.DriveLetter -and -not ($_.AccessPaths -like '\\\\?\\Volume{*}\\')) { [string]$_.DriveLetter + ':' } }}"
    )
    return [entry.strip().rstrip('\\') for entry in powershell(script).splitlines() if entry.strip()]


def flash_windows(disk, list_disks, path, expected):
    from contextlib import ExitStack
    from ctypes import wintypes
    import msvcrt

    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    kernel.CreateFileW.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, wintypes.LPVOID,
                                   wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE]
    kernel.CreateFileW.restype = wintypes.HANDLE
    kernel.CloseHandle.argtypes = [wintypes.HANDLE]
    kernel.DeviceIoControl.argtypes = [wintypes.HANDLE, wintypes.DWORD, wintypes.LPVOID, wintypes.DWORD,
                                       wintypes.LPVOID, wintypes.DWORD, ctypes.POINTER(wintypes.DWORD), wintypes.LPVOID]

    def open_device(device, flags=0):
        handle = kernel.CreateFileW(device, 0xC0000000, 3, None, 3, flags, None)
        if handle == ctypes.c_void_p(-1).value:
            raise ctypes.WinError(ctypes.get_last_error())
        return handle

    def ioctl(handle, code):
        result = wintypes.DWORD()
        if not kernel.DeviceIoControl(handle, code, None, 0, None, 0, ctypes.byref(result), None):
            raise ctypes.WinError(ctypes.get_last_error())

    if not disk.name.isascii() or not disk.name.isdigit():
        raise ValueError('Numéro de disque invalide.')
    recheck(disk, list_disks)
    with path.open('rb') as source, ExitStack() as locks:
        for volume in windows_partitions(disk.name):
            volume_path = '\\\\.\\' + volume if re.fullmatch('[A-Z]:', volume, re.I) else volume
            handle = open_device(volume_path)
            locks.callback(kernel.CloseHandle, handle)
            ioctl(handle, 0x00090018)  # FSCTL_LOCK_VOLUME
            ioctl(handle, 0x00090020)  # FSCTL_DISMOUNT_VOLUME
        recheck(disk, list_disks)
        handle = open_device('\\\\.\\PhysicalDrive' + disk.name, 0x80000000)  # FILE_FLAG_WRITE_THROUGH
        try:
            fd = msvcrt.open_osfhandle(handle, os.O_RDWR | os.O_BINARY)
        except OSError:
            kernel.CloseHandle(handle)
            raise
        with os.fdopen(fd, 'r+b', buffering=0) as output:
            progress = Progress('Écriture de la clé USB…', IMAGE_BYTES)
            written = 0
            for block in iter(lambda: source.read(BLOCK), b''):
                if written + len(block) > IMAGE_BYTES or output.write(block) != len(block):
                    raise ValueError('Écriture USB incomplète.')
                written += len(block)
                progress.update(written)
            progress.finish()
            os.fsync(output.fileno())
            output.seek(0)
            if written != IMAGE_BYTES or digest_image(output, 'Vérification de la clé…') != expected:
                raise ValueError('La relecture ne correspond pas à l’image publiée.')
            print('Relecture SHA-256 : OK', flush=True)
            ejected = False
            try:
                raw_handle = msvcrt.get_osfhandle(output.fileno())
                ioctl(raw_handle, 0x002D4808)  # IOCTL_STORAGE_EJECT_MEDIA
                ejected = True
            except OSError:
                pass
        if ejected:
            print(f'Disque {disk.name} démonté et éjecté.', flush=True)
        else:
            print(f'Disque {disk.name} démonté et synchronisé (retire la clé en toute sécurité).', flush=True)


def check_unix_tools():
    required = ['dd', 'sync'] + (['diskutil'] if sys.platform == 'darwin' else ['lsblk', 'umount'])
    missing = [tool for tool in required if not shutil.which(tool)]
    if missing:
        raise ValueError(f'Outils système manquants : {", ".join(missing)}')


def main():
    parser = argparse.ArgumentParser(description='Préparer une clé USB d’installation Tarkin Linux.')
    parser.add_argument('--tag', help='tag GitHub précis à télécharger (ex. tarkin-v0.1.0)')
    parser.add_argument('--image', type=Path, help='image .img déjà téléchargée à vérifier avec la publication')
    parser.add_argument('--tmp-dir', type=Path, help='dossier temporaire avec au moins 10 Go libres')
    args = parser.parse_args()

    if sys.platform == 'darwin':
        check_unix_tools()
        list_disks = mac_disks
    elif sys.platform.startswith('linux'):
        check_unix_tools()
        list_disks = linux_disks
    elif sys.platform == 'win32':
        if not ctypes.windll.shell32.IsUserAnAdmin():
            raise ValueError('Ouvre PowerShell en tant qu’administrateur.')
        list_disks = windows_disks
    else:
        raise ValueError('Système non pris en charge. Utilise Linux, macOS ou Windows.')

    print(f'Recherche des publications sur github.com/{REPO}…', flush=True)
    releases = list_releases()
    release = choose_release(releases, args.tag)
    if not release:
        print('Annulé.')
        return

    print(f'\nPublication sélectionnée : {release.tag}', flush=True)
    expected = expected_checksum(release)
    tmp_parent = str(args.tmp_dir.resolve()) if args.tmp_dir else None
    if tmp_parent and not Path(tmp_parent).is_dir():
        raise ValueError(f'Dossier temporaire introuvable : {tmp_parent}')

    with tempfile.TemporaryDirectory(prefix='tarkin-usb-', dir=tmp_parent) as tmp:
        scratch = Path(tmp)
        path = args.image.resolve() if args.image else scratch / IMAGE
        if not args.image:
            unpack(release, path, scratch)
        st = path.stat()
        if not stat.S_ISREG(st.st_mode) or st.st_size != IMAGE_BYTES:
            raise ValueError('Le fichier doit être une image brute de 6 Gio.')
        with path.open('rb') as source:
            actual = digest_image(source, 'Vérification SHA-256 de l’image…')
        if actual != expected:
            raise ValueError('L’image ne correspond pas à cette publication.')
        print(f'Empreinte SHA-256 vérifiée : {actual} (OK)', flush=True)

        disk = choose_disk(list_disks)
        if not disk:
            print('Annulé. Aucune donnée n’a été écrite.')
            return
        recheck(disk, list_disks)
        if not confirm_flash(disk, release.tag):
            return
        flash = flash_windows if sys.platform == 'win32' else flash_unix
        flash(disk, list_disks, path, expected)

    print('\nClé prête, vérifiée et démontée ! Démarre le Tarkin avec Ctrl+U.')


if __name__ == '__main__':
    try:
        main()
    except (OSError, EOFError, ValueError, KeyError, subprocess.SubprocessError) as error:
        sys.exit(f'Erreur : {error}')
    except KeyboardInterrupt:
        sys.exit('Interrompu.')
