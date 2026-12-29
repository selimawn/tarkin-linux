#!/bin/sh
# Download and extract a pinned chromiumos kernel snapshot.
# Default KERNEL_REF is a173 (6.6.119); a rebase sets KERNEL_REF to another
# commit and uses a separate work/out tree (see build/lib.sh).
# googlesource +archive gzip is not bit-identical across downloads; we verify
# the tree of regular-file contents instead (see kernel/manifest.json).
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/build/lib.sh"
mkdir -p "$DL" "$WORK/src" "$REPO_OUT"

# A stamp of every kernel patch we apply. If the tree is already extracted
# but the stamp does not match (stale 0004 late_probe, old 0005, …), we
# re-extract so patches apply cleanly.
PATCH_LIST="
$PATCH_HACKS
$PATCH_PMQOS
$PATCH_NAU8825_NULL
$PATCH_NAU8825_TRIM
$PATCH_NAU8825_RT5650
$PATCH_RT5645_JD
$PATCH_PANFROST_MT8189
"
# Optional 6.6.147 DRM/audio/media/SoC patches (0007-0019), only when present in PATCH_DIR.
for _p in "$PATCH_MTK_CURSOR" "$PATCH_MTK_FLIPDONE" "$PATCH_MTK_OVL_10BIT" "$PATCH_RT5650_BCLK" \
	"$PATCH_ETDM_BITLEN" "$PATCH_AFE_RPM" "$PATCH_RT5650_WIDTH" \
	"$PATCH_VDEC_CAPFMT" "$PATCH_VDEC_NOHEVC" "$PATCH_VDEC_HEVC_SINGLE" "$PATCH_VDEC_10BIT" \
	"$PATCH_MMSYS_NOCLK" "$PATCH_PINCTRL_QUIET"; do
	if [ -f "$_p" ]; then
		PATCH_LIST="$PATCH_LIST$_p
"
	fi
done
patch_stamp() {
	# shellcheck disable=SC2086
	cat $PATCH_LIST | sha256sum | awk '{print $1}'
}
STAMP_FILE=$KSRC/.tarkin-patches.sha256
STATUS_FILE=$REPO_OUT/patch-status.txt

apply_optional_patch() {
	# $1=patch file, $2=marker string already in the target after apply
	# $3=source file relative to KSRC
	patchfile=$1
	marker=$2
	rel=$3
	if [ ! -f "$patchfile" ]; then
		echo "patch manquant: $patchfile" >&2
		exit 1
	fi
	if grep -qF "$marker" "$KSRC/$rel"; then
		echo "déjà appliqué: $(basename "$patchfile")"
		echo "DROPPED_OR_PRESENT $(basename "$patchfile") marker already in $rel" >> "$STATUS_FILE"
		return 0
	fi
	echo "application de $(basename "$patchfile")"
	if ! patch -d "$KSRC" -p1 --forward --batch < "$patchfile"; then
		echo "échec de $(basename "$patchfile")" >&2
		echo "FAILED $(basename "$patchfile")" >> "$STATUS_FILE"
		exit 1
	fi
	grep -qF "$marker" "$KSRC/$rel" \
		|| { echo "marqueur absent après $patchfile: $marker" >&2; exit 1; }
	echo "APPLIED $(basename "$patchfile")" >> "$STATUS_FILE"
}

# Audio patches only (0002, 0003, 0004, 0006, 0009-0012). Never apply the GPU patch here.
apply_audio_patches() {
	apply_optional_patch "$PATCH_NAU8825_NULL" \
		"mt8189_codec_is_dummy" \
		"sound/soc/mediatek/mt8189/mt8189-nau8825.c"
	apply_optional_patch "$PATCH_NAU8825_TRIM" \
		"mt8189_trim_frontend_dai_links" \
		"sound/soc/mediatek/mt8189/mt8189-nau8825.c"
	# Marker is unique to the rewritten 0004 (jack pins + no late_probe).
	apply_optional_patch "$PATCH_NAU8825_RT5650" \
		"mt8189_rt5650_jack_pins" \
		"sound/soc/mediatek/mt8189/mt8189-nau8825.c"
	apply_optional_patch "$PATCH_RT5645_JD" \
		"realtek,level-trigger-irq" \
		"sound/soc/codecs/rt5645.c"
	# 0009 (patches-6.6.147 only): RT5650 PLL input = real I2S BCLK.
	if [ -f "$PATCH_RT5650_BCLK" ]; then
		apply_optional_patch "$PATCH_RT5650_BCLK" \
			"mt8189_i2s_slot_width" \
			"sound/soc/mediatek/mt8189/mt8189-nau8825.c"
	fi
	# 0010 / 0011 (patches-6.6.147 only): AFE ETDM bit length, AFE runtime PM.
	if [ -f "$PATCH_ETDM_BITLEN" ]; then
		apply_optional_patch "$PATCH_ETDM_BITLEN" \
			"REG_BIT_LENGTH is the number of valid data bits" \
			"sound/soc/mediatek/mt8189/mt8189-dai-i2s.c"
	fi
	if [ -f "$PATCH_AFE_RPM" ]; then
		apply_optional_patch "$PATCH_AFE_RPM" \
			"err_pm_put:" \
			"sound/soc/mediatek/mt8189/mt8189-afe-pcm.c"
	fi
	if [ -f "$PATCH_RT5650_WIDTH" ]; then
		apply_optional_patch "$PATCH_RT5650_WIDTH" \
			"failed to set rt5650 slot width" \
			"sound/soc/mediatek/mt8189/mt8189-nau8825.c"
	fi
}

# Display (mediatek-drm) patches 0007, 0008: only for trees that ship them
# (kernel/patches-6.6.147). The a173 patch dir has none, so nothing changes there.
apply_display_patches() {
	if [ -f "$PATCH_MTK_CURSOR" ]; then
		apply_optional_patch "$PATCH_MTK_CURSOR" \
			"drm->mode_config.cursor_width = 512;" \
			"drivers/gpu/drm/mediatek/mtk_drm_drv.c"
	fi
	if [ -f "$PATCH_MTK_FLIPDONE" ]; then
		apply_optional_patch "$PATCH_MTK_FLIPDONE" \
			"drm_atomic_helper_wait_for_flip_done(dev, state);" \
			"drivers/gpu/drm/mediatek/mtk_drm_drv.c"
	fi
	if [ -f "${PATCH_MTK_OVL_10BIT:-}" ]; then
		apply_optional_patch "$PATCH_MTK_OVL_10BIT" \
			"layer_10bit_mask" \
			"drivers/gpu/drm/mediatek/mtk_disp_ovl.c"
	fi
}

# Media patches 0013/0014/0017 (patches-6.6.147 only): stateless vdec CAPTURE
# format, single-core HEVC (S265) via inst->vsi_core + patched scp.img.
apply_media_patches() {
	if [ -f "$PATCH_VDEC_CAPFMT" ]; then
		apply_optional_patch "$PATCH_VDEC_CAPFMT" \
			"mtk_vcodec_dec_set_stateless_cap_fmt" \
			"drivers/media/platform/mediatek/vcodec/decoder/mtk_vcodec_dec.c"
	fi
	if [ -f "${PATCH_VDEC_NOHEVC:-}" ] \
		&& ! grep -qF "vdec_hevc_slice_single_decode" \
			"$KSRC/drivers/media/platform/mediatek/vcodec/decoder/vdec/vdec_hevc_req_multi_if.c"; then
		apply_optional_patch "$PATCH_VDEC_NOHEVC" \
			"INIT overruns its context and crashes the SCP." \
			"drivers/media/platform/mediatek/vcodec/decoder/vdec/vdec_hevc_req_multi_if.c"
	fi
	if [ -f "${PATCH_VDEC_HEVC_SINGLE:-}" ]; then
		apply_optional_patch "$PATCH_VDEC_HEVC_SINGLE" \
			"vdec_hevc_slice_single_decode" \
			"drivers/media/platform/mediatek/vcodec/decoder/vdec/vdec_hevc_req_multi_if.c"
	fi
	if [ -f "${PATCH_VDEC_10BIT:-}" ]; then
		apply_optional_patch "$PATCH_VDEC_10BIT" \
			"(ctx->picinfo.buf_w * 5 / 4) : ctx->picinfo.buf_w;" \
			"drivers/media/platform/mediatek/vcodec/decoder/mtk_vcodec_dec.c"
	fi
}

# GPU patch only (0005).
apply_gpu_patches() {
	apply_optional_patch "$PATCH_PANFROST_MT8189" \
		"mediatek_mt8189_data" \
		"drivers/gpu/drm/panfrost/panfrost_drv.c"
}

# SoC/pinctrl cleanup patches 0015/0016 (patches-6.6.147 only).
apply_soc_patches() {
	if [ -f "${PATCH_MMSYS_NOCLK:-}" ]; then
		apply_optional_patch "$PATCH_MMSYS_NOCLK" \
			"if (mmsys->data->clk_driver)" \
			"drivers/soc/mediatek/mtk-mmsys.c"
	fi
	if [ -f "${PATCH_PINCTRL_QUIET:-}" ]; then
		apply_optional_patch "$PATCH_PINCTRL_QUIET" \
			"Sparse field tables are normal on MediaTek SoCs" \
			"drivers/pinctrl/mediatek/pinctrl-mtk-common-v2.c"
	fi
}

WANT_STAMP=$(patch_stamp)
echo "KERNEL_REF=$KERNEL_REF"
echo "KSRC=$KSRC"
echo "PATCH_DIR=$PATCH_DIR"
echo "TAR=$KERNEL_TAR"

# Reuse a fully patched tree when the stamp still matches.
if [ -f "$KSRC/Makefile" ] && [ -f "$STAMP_FILE" ] \
	&& [ "$(cat "$STAMP_FILE")" = "$WANT_STAMP" ] \
	&& [ "${FETCH_EXTRACT_ONLY:-0}" != 1 ]; then
	echo "source déjà extraite et patchée (stamp $WANT_STAMP): $KSRC"
	exit 0
fi

# Stale or partial tree (e.g. old 0004 late_probe / old 0005): start over.
if [ -d "$KSRC" ] && [ -f "$KSRC/Makefile" ]; then
	echo "arbre noyau périmé ou incomplet — nouvelle extraction" >&2
	rm -rf "$KSRC"
fi

HAVE_PIN=0
if [ -n "${MANIFEST:-}" ] && [ -f "$MANIFEST" ]; then
	URL=$(python3 -c "import json; print(json.load(open('$MANIFEST'))['source_url'])")
	WANT=$(python3 -c "import json; print(json.load(open('$MANIFEST'))['source_tree_sha256'])")
	WANTN=$(python3 -c "import json; print(int(json.load(open('$MANIFEST'))['source_tree_files']))")
	HAVE_PIN=1
else
	URL=$KERNEL_SOURCE_URL
	WANT=
	WANTN=
fi
TAR=$KERNEL_TAR

tree_ok() {
	# prints "DIGEST  COUNT" — compare both when a manifest pin exists.
	got=$("$REPO/build/treehash.py" "$1")
	echo "tree $got"
	if [ "$HAVE_PIN" = 1 ]; then
		[ "$got" = "$WANT  $WANTN" ]
	else
		echo "$got" > "$TAR.treehash"
		return 0
	fi
}

download() {
	echo "téléchargement $URL"
	if ! curl -fL --retry 2 --connect-timeout 15 --max-time 240 -o "$TAR.partial" "$URL"; then
        [ "$HAVE_PIN" = 1 ] || return 1
        mirror="https://codeload.github.com/external-mirrors/chromiumos-third_party-kernel/tar.gz/$KERNEL_REF"
        echo "Archive amont indisponible, essai du même commit sur $mirror"
        curl -fL --retry 2 --connect-timeout 15 --max-time 240 -o "$TAR.partial" "$mirror" || return 1
    fi
	mv "$TAR.partial" "$TAR"
}

write_manifest() {
	# $1 = "DIGEST  COUNT" from treehash.py
	digest=$(echo "$1" | awk '{print $1}')
	count=$(echo "$1" | awk '{print $2}')
	out=$REPO/kernel/manifest-${KERNEL_REF_SHORT}.json
	python3 -c "
import json
p='$out'
json.dump({
    'kernel_commit': '$KERNEL_REF',
    'kernel_release_note': 'uname is filled after the first build',
    'source_url': '$URL',
    'source_archive_sha256_note': 'googlesource +archive gzip is not bit-identical across downloads; do not pin this.',
    'source_tree_sha256': '$digest',
    'source_tree_files': int('$count'),
}, open(p, 'w'), indent=2)
print('manifest écrit:', p)
"
	MANIFEST=$out
}

if [ ! -f "$TAR" ]; then
	download
fi
if ! tree_ok "$TAR"; then
	echo "tree SHA inattendu, nouveau téléchargement" >&2
	rm -f "$TAR"
	download
	tree_ok "$TAR" || { echo "tree SHA toujours faux (attendu $WANT  $WANTN)" >&2; exit 1; }
fi
if [ "$HAVE_PIN" = 1 ]; then
	echo "tarball contenu OK $WANT ($WANTN fichiers)"
else
	got=$(cat "$TAR.treehash")
	echo "tarball contenu $got (pas encore épinglé)"
	if [ ! -f "$REPO/kernel/manifest-${KERNEL_REF_SHORT}.json" ]; then
		write_manifest "$got"
	fi
fi

# Fresh extract so patches apply cleanly.
# Must run on a case-sensitive filesystem (see lib.sh / TARKIN_WORK).
rm -rf "$KSRC"
mkdir -p "$KSRC"
# Both archive forms were checked against the pinned tree hash above.
prefix=$(python3 -c 'import sys, tarfile; print(tarfile.open(sys.argv[1]).next().name)' "$TAR")
case "$prefix" in
    chromiumos-third_party-kernel-*) tar -C "$KSRC" --strip-components=1 -xzf "$TAR" ;;
    *) tar -C "$KSRC" -xzf "$TAR" ;;
esac
[ -f "$KSRC/Makefile" ] || { echo "archive inattendue: pas de Makefile" >&2; exit 1; }
gotn=$(find "$KSRC" -type f ! -type l | wc -l | tr -d ' ')
if [ "$HAVE_PIN" = 1 ] && [ "$gotn" != "$WANTN" ]; then
	echo "extraction incomplète: $gotn fichiers (attendu $WANTN)." >&2
	echo "Le système de fichiers de $KSRC est-il sensible à la casse ?" >&2
	exit 1
fi
echo "extrait $gotn fichiers dans $KSRC"

if [ "${FETCH_EXTRACT_ONLY:-0}" = 1 ]; then
	echo "extraction seule (FETCH_EXTRACT_ONLY=1): $KSRC"
	exit 0
fi

: > "$STATUS_FILE"
echo "KERNEL_REF=$KERNEL_REF" >> "$STATUS_FILE"
echo "PATCH_DIR=$PATCH_DIR" >> "$STATUS_FILE"
echo "application des patches"
# Order: compilation hacks, display NULL-guard, then audio, then GPU.
if ! patch -d "$KSRC" -p1 --forward --batch < "$PATCH_HACKS"; then
	echo "échec de $(basename "$PATCH_HACKS")" >&2
	echo "FAILED $(basename "$PATCH_HACKS")" >> "$STATUS_FILE"
	exit 1
fi
echo "APPLIED $(basename "$PATCH_HACKS")" >> "$STATUS_FILE"
if ! patch -d "$KSRC" -p1 --forward --batch < "$PATCH_PMQOS"; then
	echo "échec de $(basename "$PATCH_PMQOS")" >&2
	echo "FAILED $(basename "$PATCH_PMQOS")" >> "$STATUS_FILE"
	exit 1
fi
echo "APPLIED $(basename "$PATCH_PMQOS")" >> "$STATUS_FILE"
# Guard must be present after the second patch.
grep -q 'freq_steps || priv->step_size' "$KSRC/drivers/gpu/drm/mediatek/mtk_disp_pmqos.c" \
	|| grep -q '!priv->freq_steps' "$KSRC/drivers/gpu/drm/mediatek/mtk_disp_pmqos.c" \
	|| { echo "NULL-guard pmqos absent après patch" >&2; exit 1; }
apply_display_patches
apply_audio_patches
apply_media_patches
apply_soc_patches
apply_gpu_patches
# Refuse a stale 0004 (mixer kctl late_probe) if it somehow snuck back in.
if grep -q 'mt8189_set_kctl' "$KSRC/sound/soc/mediatek/mt8189/mt8189-nau8825.c"; then
	echo "0004 périmé (mt8189_set_kctl / late_probe) encore présent" >&2
	exit 1
fi
echo "$WANT_STAMP" > "$STAMP_FILE"
echo "source prête: $KSRC (stamp $WANT_STAMP)"
