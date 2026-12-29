#!/bin/sh
# Native arm64 Image + dtbs + modules from tarkin-diag.config + audio fragment.
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/build/lib.sh"
JOBS=${JOBS:-$(nproc)}
[ -f "$KSRC/Makefile" ] || { echo "lancer fetch-kernel.sh d'abord" >&2; exit 1; }
[ -f "$CONFIG" ] || { echo "config manquante: $CONFIG" >&2; exit 1; }
[ -f "$AUDIO_FRAG" ] || { echo "fragment audio manquant: $AUDIO_FRAG" >&2; exit 1; }
[ -f "$GPU_FRAG" ] || { echo "fragment gpu manquant: $GPU_FRAG" >&2; exit 1; }
[ -f "$BT_FRAG" ] || { echo "fragment bt manquant: $BT_FRAG" >&2; exit 1; }
[ -f "$HARDENING_FRAG" ] || { echo "fragment hardening manquant: $HARDENING_FRAG" >&2; exit 1; }

mkdir -p "$KOUT" "$KOUT_IMG"
# Base diag config (inventory already merged), then audio + gpu + bt + hardening fragments.
cp "$CONFIG" "$KOUT/.config"
"$KSRC/scripts/kconfig/merge_config.sh" -m -O "$KOUT" "$KOUT/.config" \
	"$AUDIO_FRAG" "$GPU_FRAG" "$BT_FRAG" "$HARDENING_FRAG"
cp "$KOUT/.config" "$KOUT/.config.pre-olddef"
make -C "$KSRC" O="$KOUT" ARCH=arm64 olddefconfig
if [ -n "${TARKIN_VARIANT:-}" ]; then
	mkdir -p "$REPO_OUT"
	if [ -x "$KSRC/scripts/diffconfig" ]; then
		"$KSRC/scripts/diffconfig" "$KOUT/.config.pre-olddef" "$KOUT/.config" 			| tee "$REPO_OUT/olddefconfig-diff.txt"
	fi
	cp "$KOUT/.config" "$REPO_OUT/kernel.config"
	# Notable options that must still be on after olddefconfig.
	{
		echo "KERNEL_REF=$KERNEL_REF"
		echo "--- notable options ---"
		grep -E 'CONFIG_(LOCALVERSION|SECURITY_APPARMOR|SECURITY_YAMA|SECURITY_LOCKDOWN|LSM|SND_SEQ|DRM_PANFROST|DRM_LIMA|DRM_MEDIATEK|SND_SOC_MT8189|SND_SOC_RT5645|SND_SOC_NAU8825|SND_SOC_SOF|MT7921|MT7925|BT_|CFG80211|MAC80211|USB_|PINCTRL_MT8189|KEYBOARD_CROS_EC|MOUSE_ELAN|I2C_CROS_EC|CROS_EC)=' 			"$KOUT/.config" || true
	} | tee "$REPO_OUT/notable-config.txt"
fi
# Confirm LOCALVERSION, AppArmor LSM, RT5650 machine driver, and Panfrost GPU driver.
grep -q 'CONFIG_LOCALVERSION="-tarkin-diag"' "$KOUT/.config"
grep -q '^CONFIG_SECURITY_APPARMOR=y' "$KOUT/.config"
grep -q '^CONFIG_SECURITY_YAMA=y' "$KOUT/.config"
grep -q '^CONFIG_SECURITY_LOCKDOWN_LSM=y' "$KOUT/.config"
grep -q 'apparmor' "$KOUT/.config"
! grep -q '^CONFIG_DEBUG_PINCTRL=y' "$KOUT/.config"
grep -q '^CONFIG_SND_SOC_MT8189=m' "$KOUT/.config"
grep -q '^CONFIG_SND_SOC_MT8189_NAU8825=m' "$KOUT/.config"
grep -q '^CONFIG_SND_SOC_RT5645=m' "$KOUT/.config"
grep -q '^CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL=y' "$KOUT/.config"
grep -q '^CONFIG_CPU_FREQ_GOV_SCHEDUTIL=y' "$KOUT/.config"
grep -q '^CONFIG_DRM_PANFROST=m' "$KOUT/.config"
grep -q '^CONFIG_SND_SEQUENCER=m' "$KOUT/.config"
grep -q '^CONFIG_BT_HIDP=m' "$KOUT/.config"
grep -q '^CONFIG_BT_RFCOMM=m' "$KOUT/.config"
make -C "$KSRC" O="$KOUT" ARCH=arm64 -j"$JOBS" Image dtbs
make -C "$KSRC" O="$KOUT" ARCH=arm64 -j"$JOBS" modules
cp -a "$KOUT/arch/arm64/boot/Image" "$KOUT_IMG/Image"
gzip -n -9 -k -f "$KOUT_IMG/Image"
sha256sum "$KOUT_IMG/Image"
# DTB used by conf-53 / sku 4101
test -f "$KOUT/arch/arm64/boot/dts/mediatek/mt8189-skywalker-tarkin.dtb"
test -f "$KOUT/arch/arm64/boot/dts/mediatek/mt8189-skywalker-tarkin-kb-cm1406-backlight.dtbo"
# Audio modules that must be in the tree
test -f "$KOUT/sound/soc/mediatek/mt8189/mt8189-nau8825.ko"
if [ ! -f "$KOUT/sound/soc/mediatek/mt8189/snd-soc-mt8189-afe.ko" ] \
	&& [ ! -f "$KOUT/sound/soc/mediatek/mt8189/mt8189-afe-pcm.ko" ]; then
	echo "module AFE MT8189 introuvable après compilation" >&2
	exit 1
fi
if ! find "$KOUT/sound" -name '*rt5645*.ko' | grep -q .; then
	echo "module RT5645 introuvable après compilation" >&2
	exit 1
fi
test -f "$KOUT/drivers/gpu/drm/panfrost/panfrost.ko"
test -f "$KOUT/sound/core/seq/snd-seq.ko"
test -f "$KOUT/drivers/gpu/drm/scheduler/gpu-sched.ko"
echo "kernel OK (audio + panfrost GPU modules inclus)"
