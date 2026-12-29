"""Discover paired install profiles and kernels in the configured GitHub release."""
import hashlib
import json
import tempfile
import shutil
from dataclasses import dataclass
from pathlib import Path
import re
from urllib.parse import quote
from urllib.request import Request, urlopen

REPO_FILE = Path('/etc/tarkin-github-repo')
DEFAULT_REPO = 'selimawn/tarkin-linux'
REPOSITORY = re.compile(r'[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_][A-Za-z0-9_.-]{0,99}\Z')
TAG = re.compile(r'tarkin-v[0-9][A-Za-z0-9._-]{0,60}\Z')
ASSETS = {'tarkin-kernel-arm64.tar.xz', 'tarkin-distributions.json',
          'tarkin-distributions.tar.xz', 'kernel-release.txt', 'SHA256SUMS'}
DISTROS = ('ubuntu', 'debian', 'nixos')
DOWNLOADS = Path('/var/lib/tarkin-downloads')
LIMITS = {'tarkin-distributions.tar.xz': 16*1024**2, 'tarkin-kernel-arm64.tar.xz': 512*1024**2}


def fetch(url, limit):
    req = Request(url, headers={'User-Agent': 'Tarkin-Installer', 'Accept-Encoding': 'identity'})
    with urlopen(req, timeout=8) as response:
        data = response.read(limit + 1)
    if len(data) > limit:
        raise ValueError('Réponse GitHub trop volumineuse.')
    return data


def release_assets(repo):
    release = json.loads(fetch(f'https://api.github.com/repos/{repo}/releases/latest', 128*1024))
    tag = release['tag_name']
    assets = {asset['name'] for asset in release['assets']}
    if not TAG.fullmatch(tag):
        raise ValueError('Tag de publication Tarkin invalide.')
    return tag, assets, f'https://github.com/{repo}/releases/download/{quote(tag, safe="")}'


def latest():
    repo = REPO_FILE.read_text().strip() if REPO_FILE.is_file() else DEFAULT_REPO
    if not REPOSITORY.fullmatch(repo):
        raise ValueError('Aucun dépôt GitHub configuré lors de la construction de cette clé.')
    tag, assets, downloads = release_assets(repo)
    if not ASSETS <= assets:
        raise ValueError('La dernière publication GitHub ne contient pas les fichiers Tarkin attendus.')
    version = fetch(downloads + '/kernel-release.txt', 128).decode().strip()
    if not re.fullmatch(r'[A-Za-z0-9._+-]{1,80}', version):
        raise ValueError('Version du noyau invalide.')
    catalog = json.loads(fetch(downloads + '/tarkin-distributions.json', 8192))
    if catalog['schema'] != 1 or set(catalog['distributions']) != set(DISTROS):
        raise ValueError('Catalogue de distributions incompatible.')
    lines = []
    for key in DISTROS:
        row = catalog['distributions'][key]
        for field in ('name', 'usage'):
            if not isinstance(row[field], str) or not row[field].isprintable() or len(row[field]) > 75:
                raise ValueError('Description de distribution invalide.')
        lines.append(row['name'] + ' · ' + row['usage'])
    return tag, version, lines, downloads


def download(base, name, report):
    # The URL comes from latest(), with the repository and release tag validated.
    limit = LIMITS[name]
    sums = {}
    for line in fetch(base + '/SHA256SUMS', 8192).decode('ascii').splitlines():
        match = re.fullmatch(r'([a-f0-9]{64})  ([A-Za-z0-9._-]+)', line)
        if not match or match[2] in sums:
            raise ValueError('Manifeste SHA-256 invalide.')
        sums[match[2]] = match[1]
    expected = sums.get(name)
    if not expected:
        raise ValueError('Fichier absent du manifeste GitHub.')
    DOWNLOADS.mkdir(mode=0o700, parents=True, exist_ok=True)
    tag = base.rsplit('/', 1)[-1]
    target = DOWNLOADS / (tag + '-' + name)
    h = hashlib.sha256()
    downloaded = 0
    req = Request(base + '/' + name, headers={'User-Agent': 'Tarkin-Installer', 'Accept-Encoding': 'identity'})
    with tempfile.TemporaryDirectory(dir=DOWNLOADS) as tmp:
        pending = Path(tmp) / 'download'
        with urlopen(req, timeout=15) as response, pending.open('wb') as out:
            size = int(response.headers.get('Content-Length', 0))
            if size < 0 or size > limit:
                raise ValueError('Archive GitHub trop volumineuse.')
            while block := response.read(1024*1024):
                downloaded += len(block)
                if downloaded > limit:
                    raise ValueError('Archive GitHub trop volumineuse.')
                h.update(block)
                out.write(block)
                report('Téléchargement de ' + name, min(99, downloaded*100//size) if size else 0)
        if h.hexdigest() != expected:
            raise ValueError('Empreinte de l’archive différente du manifeste GitHub.')
        pending.replace(target)
    return target


@dataclass(frozen=True)
class InstallUpdate:
    tag: str
    kernel: str
    base: str
    system: str
    kernel_bytes: int
    kernel_sha256: str
    bytes: int
    raw: str
    packed_bytes: int
    packed_sha256: str


@dataclass(frozen=True)
class InstallFiles:
    update: InstallUpdate
    kernel: Path
    root: Path


def version(value, prefix='', suffix=''):
    match = re.fullmatch(re.escape(prefix) + r'([0-9]{1,6})\.([0-9]{1,6})\.([0-9]{1,6})' + suffix, value)
    if not match:
        raise ValueError('Version de publication ou de noyau invalide.')
    return tuple(map(int, match.groups()))


def publication_version(tag):
    match = re.fullmatch(r'tarkin-v([0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6})(?:-(alpha|beta)\.([0-9]{1,6}))?', tag)
    if not match:
        raise ValueError('Version de publication invalide.')
    return version(match[1]), ('alpha', 'beta', None).index(match[2]), int(match[3] or 0)


def newer(system, local_kernel, local_tag):
    repo = REPO_FILE.read_text().strip() if REPO_FILE.is_file() else DEFAULT_REPO
    if not REPOSITORY.fullmatch(repo):
        raise ValueError('Dépôt GitHub invalide.')
    tag, assets, base = release_assets(repo)
    required = {'tarkin-install.json', 'tarkin-emmc-kernel.bin', system+'.zst'}
    if not required <= assets:
        return None
    if publication_version(tag) <= publication_version(local_tag):
        return None
    data = json.loads(fetch(base+'/tarkin-install.json', 16384))
    if data['schema'] != 1 or data['target'] != 'tarkin-4101-arm64' or data['tag'] != tag:
        raise ValueError('Publication incompatible avec cette clé.')
    kernel = data['kernel']
    if version(kernel, suffix=r'[A-Za-z0-9._+-]{0,40}') < version(local_kernel, suffix=r'[A-Za-z0-9._+-]{0,40}'):
        return None
    profile = data['profiles'][system]
    if profile['kernel'] != kernel:
        raise ValueError('Le profil et le noyau ne correspondent pas.')
    for size, limit in ((data['kernel_bytes'], 64*1024**2), (profile['bytes'], 8*1024**3),
                        (profile['packed_bytes'], 2*1024**3-1)):
        if type(size) is not int or not 0 < size <= limit:
            raise ValueError('Taille de publication invalide.')
    for digest in (data['kernel_sha256'], profile['raw'], profile['packed_sha256']):
        if not re.fullmatch(r'[0-9a-f]{64}', digest):
            raise ValueError('Empreinte de publication invalide.')
    return InstallUpdate(tag, kernel, base, system, data['kernel_bytes'], data['kernel_sha256'],
                         profile['bytes'], profile['raw'], profile['packed_bytes'], profile['packed_sha256'])


def download_exact(url, path, size, expected, report):
    req = Request(url, headers={'User-Agent': 'Tarkin-Installer', 'Accept-Encoding': 'identity'})
    h = hashlib.sha256()
    total = 0
    with urlopen(req, timeout=30) as response, path.open('xb') as f:
        while block := response.read(1024**2):
            total += len(block)
            if total > size:
                raise ValueError('Téléchargement plus volumineux que prévu.')
            h.update(block)
            f.write(block)
            report('Téléchargement de ' + path.name, total*100//size)
    if total != size or h.hexdigest() != expected:
        raise ValueError('Taille ou empreinte du téléchargement incorrecte.')


def stage(update, stack, report):
    DOWNLOADS.mkdir(mode=0o700, parents=True, exist_ok=True)
    if shutil.disk_usage(DOWNLOADS).free < update.kernel_bytes + update.packed_bytes + 32*1024**2:
        raise OSError('Pas assez de place libre sur la clé pour télécharger ce profil.')
    path = Path(stack.enter_context(tempfile.TemporaryDirectory(prefix='.install-', dir=DOWNLOADS)))
    kernel, root = path/'kernel.bin', path/(update.system+'.zst')
    download_exact(update.base+'/tarkin-emmc-kernel.bin', kernel, update.kernel_bytes, update.kernel_sha256, report)
    download_exact(update.base+'/'+root.name, root, update.packed_bytes, update.packed_sha256, report)
    return InstallFiles(update, kernel, root)
