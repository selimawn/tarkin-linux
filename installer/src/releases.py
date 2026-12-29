"""Read-only release discovery. No downloaded data is executed or installed."""
import hashlib
import json
import tempfile
from pathlib import Path
import re
from urllib.parse import quote
from urllib.request import Request, urlopen

REPO_FILE = Path('/etc/tarkin-github-repo')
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


def latest():
    repo = REPO_FILE.read_text().strip() if REPO_FILE.is_file() else ''
    if not REPOSITORY.fullmatch(repo):
        raise ValueError('Aucun dépôt GitHub configuré lors de la construction de cette clé.')
    release = json.loads(fetch(f'https://api.github.com/repos/{repo}/releases/latest', 128*1024))
    tag = release['tag_name']
    assets = {asset['name'] for asset in release['assets']}
    if not TAG.fullmatch(tag) or not ASSETS <= assets:
        raise ValueError('La dernière publication GitHub ne contient pas les fichiers Tarkin attendus.')
    downloads = f'https://github.com/{repo}/releases/download/{quote(tag, safe="")}'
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
