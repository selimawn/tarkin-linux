#!/bin/sh
# Fetch mediatek/mt8189/scp.img from upstream linux-firmware (LICENCE.mediatek).
# Loaded by the kernel from the USB rootfs; never written to device firmware.
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/build/lib.sh"
mkdir -p "$(dirname "$SCP_FW_DL")"
if [ -f "$SCP_FW_DL" ] && [ "$(sha256sum "$SCP_FW_DL" | awk '{print $1}')" = "$SCP_FW_SHA256" ]; then
	echo "scp.img déjà en cache ($SCP_FW_SHA256)"
	exit 0
fi
echo "téléchargement scp.img (linux-firmware upstream)"
curl -fL --retry 3 -o "$SCP_FW_DL.partial" "$SCP_FW_URL"
got=$(sha256sum "$SCP_FW_DL.partial" | awk '{print $1}')
if [ "$got" != "$SCP_FW_SHA256" ]; then
	echo "SHA inattendu pour scp.img: $got (attendu $SCP_FW_SHA256)" >&2
	echo "Le fichier n'est pas celui épinglé de linux-firmware ; on ne l'embarque pas." >&2
	rm -f "$SCP_FW_DL.partial"
	exit 1
fi
mv "$SCP_FW_DL.partial" "$SCP_FW_DL"
echo "scp.img OK $SCP_FW_SHA256"
