# shellcheck shell=sh
# Shared paths for the native Mac/container builder. Sourced, not executed.
REPO=${REPO:-$(cd "$(dirname "$0")/.." && pwd)}
# Large case-sensitive trees (kernel source, kbuild, rootfs) must NOT live on
# the Mac bind-mount: ~/tarkin-linux is virtiofs/APFS (case-insensitive) and
# the kernel has 13 colliding names (xt_MARK.h vs xt_mark.h, …). The container
# sets TARKIN_WORK=/var/tmp/tarkin-work (Linux volume).
DL=$REPO/dl
WORK=${TARKIN_WORK:-$REPO/work}

# The installer and the release workflow use the same pinned upstream tree.
KERNEL_REF_DEFAULT=5136a7a28f5ede573b6b2b03d243028445a452d5
KERNEL_REF=${KERNEL_REF:-$KERNEL_REF_DEFAULT}
if [ "$KERNEL_REF" != "$KERNEL_REF_DEFAULT" ]; then
    echo "Référence de noyau non prise en charge : $KERNEL_REF" >&2
    exit 1
fi
KERNEL_REF_SHORT=5136a7a28f5e
TARKIN_OUT_NAME=${TARKIN_OUT_NAME:-installer-6.6.156}
TARKIN_VARIANT=$TARKIN_OUT_NAME
KSRC=$WORK/src/linux-$TARKIN_VARIANT
KOUT=$WORK/kbuild-$TARKIN_VARIANT
KOUT_IMG=$WORK/out-$TARKIN_VARIANT
PACK=$WORK/pack-$TARKIN_VARIANT
REPO_OUT=$REPO/out/$TARKIN_OUT_NAME
PATCH_DIR=$REPO/kernel/patches-6.6.147
MANIFEST=$REPO/kernel/manifest-$KERNEL_REF_SHORT.json
KERNEL_TAR=$DL/kernel-${KERNEL_REF_SHORT}.tar.gz
KERNEL_SOURCE_URL="https://chromium.googlesource.com/chromiumos/third_party/kernel/+archive/${KERNEL_REF}.tar.gz"

CONFIG=$REPO/kernel/config/tarkin-diag.config
PATCH_HACKS=$PATCH_DIR/some-compilation-hacks.patch
PATCH_PMQOS=$PATCH_DIR/0001-mtk-disp-pmqos-null-guard-freq_steps.patch
PATCH_NAU8825_NULL=$PATCH_DIR/0002-mt8189-nau8825-null-guard-codec-dai-name.patch
PATCH_NAU8825_TRIM=$PATCH_DIR/0003-mt8189-nau8825-trim-frontends-static-minors.patch
PATCH_NAU8825_RT5650=$PATCH_DIR/0004-mt8189-nau8825-rt5650-audio-fix.patch
PATCH_PANFROST_MT8189=$PATCH_DIR/0005-drm-panfrost-add-mt8189-mali-support.patch
PATCH_RT5645_JD=$PATCH_DIR/0006-rt5645-level-trigger-irq-mt8189-jd.patch
# 6.6.147-only DRM fixes (no a173 variant: those trees skip them).
# 0007 = mainline 042b8711a0be (cursor 512x512, Mutter Wayland crash).
# 0008 = chromeos-6.6 00c9ed84f47f (commit_tail waits flip_done, not every CRTC).
PATCH_MTK_CURSOR=$PATCH_DIR/0007-drm-mediatek-sensible-cursor-size.patch
PATCH_MTK_FLIPDONE=$PATCH_DIR/0008-drm-mediatek-wait-for-flip-done-in-commit-tail.patch
# 0009 (6.6.147 only) = RT5650 PLL fed the real MT8189 I2S BCLK (32fs/64fs):
# S24_LE/S32_LE were silent (PLL programmed for 48fs). Needs 0004.
PATCH_RT5650_BCLK=$PATCH_DIR/0009-mt8189-nau8825-rt5650-pll-from-real-i2s-bclk.patch
# 0010 = ETDM BIT_LENGTH from the sample width (S24_LE = 24 valid bits), as MT8188/MT8195.
# 0011 = AFE remove(): no double pm_runtime_disable (module reload left runtime PM off).
PATCH_ETDM_BITLEN=$PATCH_DIR/0010-mt8189-afe-i2s-bit-length-is-sample-width.patch
PATCH_AFE_RPM=$PATCH_DIR/0011-mt8189-afe-balance-runtime-pm-on-remove.patch
# 0012 = RT5650 TDM_CTRL_1 data width = sample width (was left at 16 for S24_LE).
PATCH_RT5650_WIDTH=$PATCH_DIR/0012-mt8189-nau8825-rt5650-set-slot-data-width.patch
# 0013 = mtk-vcodec-dec stateless: G_FMT(CAPTURE) follows S_FMT(OUTPUT) before
# the instance exists (GStreamer got 64x64 MM21: only a 64x64 corner decoded).
PATCH_VDEC_CAPFMT=$PATCH_DIR/0013-mtk-vcodec-dec-stateless-capture-format-from-output.patch
# 0014 = mtk-vcodec-dec: no HEVC on pure single core (no kernel backend; the MT8189
# SCP firmware's single-core HEVC INIT overruns its context and crashes the SCP).
PATCH_VDEC_NOHEVC=$PATCH_DIR/0014-mtk-vcodec-dec-no-hevc-on-pure-single-core.patch
# 0015 = mtk-mmsys: do not spawn spurious clk-mt8189-mmsys.auto pdev (-22 at boot).
PATCH_MMSYS_NOCLK=$PATCH_DIR/0015-soc-mediatek-mmsys-skip-clk-pdev-on-mt8189.patch
# 0016 = pinctrl-mtk: quiet expected sparse DRV_ADV (field 22) per-pin misses.
PATCH_PINCTRL_QUIET=$PATCH_DIR/0016-pinctrl-mtk-quiet-missing-drv-adv.patch
# 0017 = mtk-vcodec-dec: enable pure single-core HEVC (S265) via inst->vsi_core
# (requires tools/scp/patch-scp-hevc.py for MT8189 scp.img buf2 relocation).
PATCH_VDEC_HEVC_SINGLE=$PATCH_DIR/0017-mtk-vcodec-dec-hevc-single-core.patch
# 0018 = drm/mediatek: preserve OVL_OP_10BIT_MODE when 8-bit cursor updates
# over 10-bit XR30 primary plane + restore gamma/CTM on CRTC enable.
PATCH_MTK_OVL_10BIT=$PATCH_DIR/0018-drm-mediatek-ovl-10bit-and-gamma-resume.patch
# 0019 = mtk-vcodec-dec: enable 10-bit HEVC Main10 & VP9 Profile 2 (MT2110T) on MT8189.
PATCH_VDEC_10BIT=$PATCH_DIR/0019-mtk-vcodec-dec-enable-10bit-mt2110t.patch
AUDIO_FRAG=$REPO/kernel/config/tarkin-audio.fragment
BT_FRAG=$REPO/kernel/config/tarkin-bt.fragment
GPU_FRAG=$REPO/kernel/config/tarkin-gpu.fragment
HARDENING_FRAG=$REPO/kernel/config/tarkin-hardening.fragment
SCP_FW_URL=${TARKIN_SCP_FW_URL:-https://gitlab.com/kernel-firmware/linux-firmware/-/raw/main/mediatek/mt8189/scp.img}
SCP_FW_SHA256=7b1d56bfe34db620be411e72a56b5bdc981e88fce5664b73a5d270ae9d821f23
SCP_FW_PATCHED_SHA256=936aee7c1c8d59479ac087a4ffb0c9ff4dd95f5eb5054070b353551952b93ff5
SCP_FW_DL=$DL/linux-firmware/mediatek/mt8189/scp.img
