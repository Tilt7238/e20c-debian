#!/usr/bin/env bash
# Write an image to an SD card. Destroys everything on the target device.
set -euo pipefail

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

usage() {
    echo "Usage: sudo $0 <image.img.xz|image.img> <device, e.g. /dev/sdX>" >&2
    exit 2
}

[[ $# -eq 2 ]] || usage
IMAGE="$1"
DEV="$2"

[[ ${EUID} -eq 0 ]] || die "run as root: sudo $0 $*"
require_cmds lsblk:util-linux findmnt:util-linux xz:xz-utils dd:coreutils
[[ -f "${IMAGE}" ]] || die "image not found: ${IMAGE}"
[[ -b "${DEV}" ]] || die "not a block device: ${DEV}"
DEV="$(realpath "${DEV}")"
[[ "$(lsblk -dn -o TYPE "${DEV}")" == "disk" ]] ||
    die "${DEV} is not a whole disk (give the disk, not a partition)"

# Refuse any disk that carries a mounted filesystem or active swap. That
# covers the system disk and everything else that is in use.
mounted="$(lsblk -n -o MOUNTPOINTS "${DEV}" | sed '/^$/d' || true)"
[[ -z "${mounted}" ]] ||
    die "${DEV} is in use, refusing. Mounted: $(echo "${mounted}" | tr '\n' ' ')"
for mp in / /boot /boot/efi /usr /var /home; do
    src="$(findmnt -n -o SOURCE --target "${mp}" 2>/dev/null || true)"
    [[ -n "${src}" && -b "${src}" ]] || continue
    # Walk up through partitions, LVM and dm-crypt to the underlying disks.
    if lsblk -n -s -o PATH "${src}" 2>/dev/null | grep -qx "${DEV}"; then
        die "${DEV} holds ${mp} of the running system, refusing"
    fi
done
if [[ -n "$(lsblk -n -o NAME "${DEV}" | tail -n +2)" ]] &&
    lsblk -n -o TYPE "${DEV}" | grep -Eqx 'lvm|crypt|raid[0-9]*'; then
    die "${DEV} is part of an active LVM, RAID or encrypted volume, refusing"
fi

if [[ -f "${IMAGE}.sha256" ]]; then
    log "Verifying checksum"
    (cd "$(dirname "${IMAGE}")" && sha256sum -c "$(basename "${IMAGE}").sha256") ||
        die "checksum mismatch"
fi

log "Target device"
lsblk -d -o NAME,MODEL,VENDOR,SIZE,TRAN,RM,RO "${DEV}"
echo
log "Existing partitions (will be destroyed)"
lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS "${DEV}"
echo
[[ "$(lsblk -dn -o RO "${DEV}")" == "0" ]] || die "${DEV} is read-only"
if [[ "$(lsblk -dn -o RM "${DEV}")" != "1" ]]; then
    warn "${DEV} is not reported as removable. Check very carefully that it is the right device."
fi

echo "ALL DATA ON ${DEV} WILL BE LOST."
read -r -p "Type the device name (${DEV}) to continue: " answer
[[ "${answer}" == "${DEV}" ]] || die "confirmation did not match, nothing written"

log "Writing ${IMAGE} to ${DEV}"
case "${IMAGE}" in
    *.xz) xz -dc "${IMAGE}" | dd of="${DEV}" bs=4M iflag=fullblock oflag=direct conv=fsync status=progress ;;
    *)    dd if="${IMAGE}" of="${DEV}" bs=4M oflag=direct conv=fsync status=progress ;;
esac
sync
blockdev --rereadpt "${DEV}" 2>/dev/null || true
log "Done. The card can be removed."
