"""Record the content and transport digests of a built distribution image."""
import hashlib
import json
from pathlib import Path
import sys

raw, packed = map(Path, sys.argv[1:3])
def sha(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()

profile = {'kernel': sys.argv[3], 'bytes': raw.stat().st_size, 'raw': sha(raw),
           'packed_bytes': packed.stat().st_size, 'packed_sha256': sha(packed)}
packed.with_suffix('.json').write_text(json.dumps(profile, sort_keys=True) + '\n')
