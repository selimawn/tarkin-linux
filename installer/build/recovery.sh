#!/bin/bash
# Official stable Skywalker recovery, pinned from Google's recovery2.json.
# Extract only the installed system components. Never execute code from the ZIP.
set -euo pipefail
mkdir -p /w/installer/recovery /w/installer/payload
cd /w/installer/recovery
if ! command -v veritysetup >/dev/null; then
    apt-get update -qq
    apt-get install -y --no-install-recommends cryptsetup-bin
fi
file=chromeos_16868.39.0_skywalker_recovery_stable-channel_SkywalkerMPKeys-v15.bin
if [ ! -f skywalker.zip ]; then
    curl -fsSL --retry 3 "https://dl.google.com/dl/edgedl/chromeos/recovery/$file.zip" -o skywalker.zip.part
    mv skywalker.zip.part skywalker.zip
fi
echo '127602961c279f52ce00d8341b29b772f706c9af84d77858ceb3f9d8b72a5590  skywalker.zip' | sha256sum -c -
if [ ! -f "$file" ]; then
    python3 - "$file" <<'PY'
from zipfile import ZipFile
from pathlib import Path
import sys
name = sys.argv[1]
with ZipFile('skywalker.zip') as z, z.open(name) as source, open(name+'.partial','wb') as out:
    while block := source.read(4*1024**2):
        if block.count(0) == len(block):
            out.seek(len(block), 1)
        else:
            out.write(block)
    out.truncate()
Path(name+'.partial').replace(name)
PY
fi
echo "44ad2d89e3bcd8609db7c699566e99fd8c743a1fac619ff7e3163cdc54270cdc  $file" | sha256sum -c -
if [ "${TARKIN_CI_PACK:-0}" = 1 ]; then rm -f skywalker.zip; fi
PYTHONPATH=/work/installer/src python3 -B /work/installer/build/recovery.py "$file"
