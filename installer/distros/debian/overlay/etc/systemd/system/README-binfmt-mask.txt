systemd-binfmt.service, proc-sys-fs-binfmt_misc.mount and
proc-sys-fs-binfmt_misc.automount are masked (symlinks to /dev/null)
because CONFIG_BINFMT_MISC=m and the module is not loaded at boot, so
the mount/service fail and leave systemd degraded. This image does
not need binfmt. On a live stick already booted, mask + systemctl
reset-failed clears the degraded state without a reboot.
