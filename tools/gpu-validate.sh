#!/bin/sh
# GPU validation for Tarkin (Mali-G57 / Panfrost).
# Run on the device after a Ctrl+U boot, as selim (video+render groups).
#
# What this checks:
#   1. panfrost bound to 13000000.gpu, GPU ID 0x9093, no early MMU faults
#   2. The render node is panfrost (usually card1 / renderD129);
#      mediatek-drm is the display (card0 / renderD128)
#   3. kmscube: ALWAYS open the mediatek-drm KMS card (-D). The panfrost
#      card has no connectors and cannot scan out. Mesa should pick the
#      panfrost render node for GLES. Default run is 600 frames
#      (~10 s at 60 Hz), not a 2-second flash.
#   4. glmark2-es2-drm if installed: a short real benchmark, not --validate
#   5. Optional 10-minute soak with thermal + devfreq logging
#
# Usage:
#   sudo tools/gpu-validate.sh           # or /usr/local/sbin/gpu-validate
#   sudo tools/gpu-validate.sh --soak    # also run the 10-minute soak
set -eu

SOAK=0
for a in "$@"; do
	case "$a" in
		--soak) SOAK=1 ;;
		-h|--help)
			echo "usage: $0 [--soak]"
			exit 0
			;;
	esac
done

LOGDIR=${LOGDIR:-/tmp/tarkin-gpu-validate}
mkdir -p "$LOGDIR"
ts() { date '+%Y-%m-%d %H:%M:%S %z'; }
log() { echo "[$(ts)] $*" | tee -a "$LOGDIR/validate.log"; }
fail=0
note_fail() { log "FAIL: $*"; fail=1; }

log "=== Tarkin GPU validation ==="
log "kernel: $(uname -r)"
log "logs: $LOGDIR"

# --- dmesg / bind ---
dmesg -T 2>/dev/null | grep -iE 'panfrost|mali-g57|13000000\.gpu' > "$LOGDIR/dmesg-panfrost.txt" || true
if ! grep -q 'mali-g57 id 0x9093' "$LOGDIR/dmesg-panfrost.txt"; then
	# probe message might have been flushed from the ring buffer
	if [ -r /sys/bus/platform/devices/13000000.gpu/driver ]; then
		drv=$(basename "$(readlink /sys/bus/platform/devices/13000000.gpu/driver)")
		log "driver bound: $drv (dmesg probe line not in ring)"
		[ "$drv" = panfrost ] || note_fail "13000000.gpu not bound to panfrost (got $drv)"
	else
		note_fail "panfrost did not log mali-g57 id 0x9093 and device is unbound"
	fi
else
	log "probe: $(grep 'mali-g57 id 0x9093' "$LOGDIR/dmesg-panfrost.txt" | tail -1)"
fi

# MMU / page-fault check (any panfrost fault is a problem)
dmesg -T 2>/dev/null | grep -iE 'panfrost.*(fault|MMU|Unhandled Page)' > "$LOGDIR/dmesg-mmu.txt" || true
if [ -s "$LOGDIR/dmesg-mmu.txt" ]; then
	note_fail "MMU / page faults in dmesg (see $LOGDIR/dmesg-mmu.txt)"
	cat "$LOGDIR/dmesg-mmu.txt" | tee -a "$LOGDIR/validate.log"
else
	log "no panfrost MMU faults in dmesg"
fi

# --- DRM nodes: pick display vs render correctly ---
DISP_CARD=""
PF_CARD=""
PF_RENDER=""
for n in /sys/class/drm/card[0-9]*; do
	[ -d "$n" ] || continue
	[ -e "$n/dev" ] || continue
	# skip renderC-style; we want cardN directories not cardN-XXX connectors
	base=$(basename "$n")
	case "$base" in card[0-9]|card[0-9][0-9]) ;; *) continue ;; esac
	drv=$(basename "$(readlink "$n/device/driver" 2>/dev/null || echo unknown)")
	devnode=/dev/dri/$base
	log "DRM $base driver=$drv"
	if [ "$drv" = mediatek-drm ]; then
		DISP_CARD=$devnode
	fi
	if [ "$drv" = panfrost ]; then
		PF_CARD=$devnode
	fi
done
for n in /sys/class/drm/renderD*; do
	[ -d "$n" ] || continue
	drv=$(basename "$(readlink "$n/device/driver" 2>/dev/null || echo unknown)")
	devnode=/dev/dri/$(basename "$n")
	log "DRM $(basename "$n") driver=$drv"
	if [ "$drv" = panfrost ]; then
		PF_RENDER=$devnode
	fi
done

if [ -z "$PF_CARD$PF_RENDER" ]; then
	note_fail "no panfrost DRM node found"
else
	log "panfrost card=${PF_CARD:-none} render=${PF_RENDER:-none}"
	log "display (mediatek-drm)=${DISP_CARD:-none}"
fi

# kmscube needs a KMS device with a connected connector (eDP on mediatek-drm).
# The panfrost card has no connectors; passing it to -D is always wrong.
KMS_CARD=$DISP_CARD
if [ -z "$KMS_CARD" ]; then
	KMS_CARD=/dev/dri/card0
	log "WARN: no mediatek-drm card found, falling back to $KMS_CARD"
fi

# If eglinfo is present, record which renderer Mesa would pick.
if command -v eglinfo >/dev/null 2>&1; then
	eglinfo -B > "$LOGDIR/eglinfo-B.txt" 2>&1 || eglinfo > "$LOGDIR/eglinfo-B.txt" 2>&1 || true
	if grep -qiE 'llvmpipe|softpipe|swrast' "$LOGDIR/eglinfo-B.txt"; then
		log "WARN: eglinfo mentions a software renderer (see $LOGDIR/eglinfo-B.txt)"
	fi
	if grep -qi panfrost "$LOGDIR/eglinfo-B.txt"; then
		log "eglinfo: panfrost listed"
	else
		log "eglinfo ran (see $LOGDIR/eglinfo-B.txt)"
	fi
fi

# --- kmscube ---
# 600 frames is ~10 s at 60 Hz — long enough to catch a late MMU fault or a
# scanout glitch. (-c 120 was only ~2 s and was not a meaningful test.)
KMSCUBE_FRAMES=${KMSCUBE_FRAMES:-600}

run_kmscube() {
	if ! command -v kmscube >/dev/null 2>&1; then
		log "SKIP kmscube (not installed)"
		return 0
	fi
	if [ -z "$DISP_CARD" ]; then
		note_fail "kmscube: no mediatek-drm KMS card (panfrost has no connectors)"
		return 0
	fi
	log "kmscube -D $KMS_CARD -c $KMSCUBE_FRAMES  (display=mediatek-drm, render should be panfrost)"
	if kmscube -D "$KMS_CARD" -c "$KMSCUBE_FRAMES" > "$LOGDIR/kmscube.txt" 2>&1; then
		if grep -qiE 'llvmpipe|softpipe|swrast' "$LOGDIR/kmscube.txt"; then
			note_fail "kmscube used a software renderer (see $LOGDIR/kmscube.txt)"
		elif grep -E 'fps|FPS' "$LOGDIR/kmscube.txt" > /dev/null; then
			log "kmscube ok: $(grep -E 'fps|FPS' "$LOGDIR/kmscube.txt" | tail -3 | tr '\n' ' ')"
		else
			log "kmscube exit 0 (see $LOGDIR/kmscube.txt)"
		fi
	else
		note_fail "kmscube on $KMS_CARD failed (see $LOGDIR/kmscube.txt)"
	fi
}
run_kmscube

# --- glmark2 ---
# --validate is a scene self-check, not a GPU performance or stability test.
# Do not log flags that are not actually passed to the binary.
run_glmark() {
	bin=""
	for c in glmark2-es2-drm glmark2-drm glmark2-es2; do
		if command -v "$c" >/dev/null 2>&1; then
			bin=$c
			break
		fi
	done
	if [ -z "$bin" ]; then
		log "SKIP glmark2 (not installed)"
		return 0
	fi
	log "$bin short run: tess/terrain/shading, 2 s each"
	if "$bin" -b tess:duration=2.0 -b terrain:duration=2.0 -b shading:duration=2.0 \
		> "$LOGDIR/glmark2-run.txt" 2>&1 \
		|| "$bin" > "$LOGDIR/glmark2-run.txt" 2>&1; then
		if grep -qiE 'llvmpipe|softpipe|swrast' "$LOGDIR/glmark2-run.txt"; then
			note_fail "glmark2 used a software renderer (see $LOGDIR/glmark2-run.txt)"
		fi
		if grep -i 'glmark2 Score' "$LOGDIR/glmark2-run.txt"; then
			log "glmark2: $(grep -i 'glmark2 Score' "$LOGDIR/glmark2-run.txt" | tail -1)"
		else
			log "glmark2 ran (see $LOGDIR/glmark2-run.txt)"
		fi
	else
		note_fail "glmark2 failed (see $LOGDIR/glmark2-run.txt)"
	fi
}
run_glmark

# Prefer a GPU / SoC / big-cluster thermal zone. thermal_zone0 is often a
# charger or board NTC and is the wrong sensor for a Mali soak.
pick_thermal() {
	fallback=""
	fallback_type=""
	for z in /sys/class/thermal/thermal_zone*; do
		[ -f "$z/temp" ] && [ -r "$z/type" ] || continue
		typ=$(cat "$z/type" 2>/dev/null || echo unknown)
		case "$typ" in
			*gpu*|*mali*|*GPU*|*soc*|*cpu-big*|*cpu_big*|*big*)
				echo "$z/temp $typ"
				return 0
				;;
		esac
		if [ -z "$fallback" ]; then
			fallback="$z/temp"
			fallback_type=$typ
		fi
	done
	if [ -n "$fallback" ]; then
		echo "$fallback $fallback_type"
		return 0
	fi
	return 1
}

# --- soak ---
if [ "$SOAK" = 1 ]; then
	log "10-minute soak (kmscube loop + thermal/devfreq)"
	THERM=""
	THERM_TYPE=""
	if therm_line=$(pick_thermal); then
		THERM=${therm_line% *}
		THERM_TYPE=${therm_line#* }
	fi
	DF=""
	for d in /sys/class/devfreq/*gpu* /sys/class/devfreq/*mali* /sys/bus/platform/devices/13000000.gpu/devfreq/*; do
		if [ -f "$d/cur_freq" ]; then
			DF=$d
			break
		fi
	done
	log "thermal=${THERM:-none} type=${THERM_TYPE:-unknown} devfreq=${DF:-none}"
	{
		echo "# time  temp_mC  cur_freq  governor"
		end=$(( $(date +%s) + 600 ))
		# background kmscube on the display KMS card, never the panfrost card
		if command -v kmscube >/dev/null 2>&1 && [ -n "$DISP_CARD" ]; then
			kmscube -D "$DISP_CARD" > "$LOGDIR/soak-kmscube.txt" 2>&1 &
			kpid=$!
		else
			kpid=""
			log "WARN: soak running without kmscube load (no binary or no display card)"
		fi
		while [ "$(date +%s)" -lt "$end" ]; do
			temp="NA"; freq="NA"; gov="NA"
			[ -n "$THERM" ] && temp=$(cat "$THERM" 2>/dev/null || echo NA)
			[ -n "$DF" ] && freq=$(cat "$DF/cur_freq" 2>/dev/null || echo NA)
			[ -n "$DF" ] && gov=$(cat "$DF/governor" 2>/dev/null || echo NA)
			echo "$(date +%s)  $temp  $freq  $gov"
			sleep 5
		done
		if [ -n "$kpid" ]; then
			kill "$kpid" 2>/dev/null || true
			wait "$kpid" 2>/dev/null || true
		fi
	} | tee "$LOGDIR/soak.csv"
	# Post-soak MMU check
	dmesg -T 2>/dev/null | grep -iE 'panfrost.*(fault|MMU|Unhandled Page)' > "$LOGDIR/dmesg-mmu-after-soak.txt" || true
	if [ -s "$LOGDIR/dmesg-mmu-after-soak.txt" ]; then
		note_fail "MMU faults appeared during/after soak"
	else
		log "soak complete, no new MMU faults"
	fi
fi

if [ "$fail" -ne 0 ]; then
	log "RESULT: FAIL (see $LOGDIR)"
	exit 1
fi
log "RESULT: PASS"
exit 0
