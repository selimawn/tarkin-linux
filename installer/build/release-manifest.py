"""Assemble the online install index from verified build outputs."""
import hashlib
import json
from pathlib import Path
import re
import sys

out = Path(sys.argv[1])
tag = sys.argv[2]
if not re.fullmatch(r'tarkin-v[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}(?:-(?:alpha|beta)\.[0-9]{1,6})?', tag):
    raise ValueError('Expected tarkin-vMAJOR.MINOR.PATCH, optionally followed by -alpha.N or -beta.N')
kernel = (out/'kernel-release.txt').read_text().strip()
blob = out/'tarkin-emmc-kernel.bin'
with blob.open('rb') as f:
    kernel_hash = hashlib.file_digest(f, 'sha256').hexdigest()
profiles = {}
for distro in ('ubuntu', 'debian', 'nixos'):
    profile = json.loads((out/(distro+'.json')).read_text())
    blob_name = distro+'.zst'
    file = out/blob_name
    if profile['kernel'] != kernel or profile['packed_bytes'] != file.stat().st_size:
        raise ValueError(f'Profile {distro} does not match the kernel build')
    if not 0 < file.stat().st_size < 2*1024**3:
        raise ValueError(f'Profile {distro} exceeds GitHub Releases’ single-file limit')
    with file.open('rb') as f:
        if profile['packed_sha256'] != hashlib.file_digest(f, 'sha256').hexdigest():
            raise ValueError(f'Transport hash mismatch: {blob_name}')
    profiles[distro] = profile
manifest = {'schema': 1, 'target': 'tarkin-4101-arm64', 'tag': tag, 'kernel': kernel,
            'kernel_bytes': blob.stat().st_size, 'kernel_sha256': kernel_hash,
            'profiles': profiles}
(out/'tarkin-install.json').write_text(json.dumps(manifest, indent=2, sort_keys=True) + '\n')
