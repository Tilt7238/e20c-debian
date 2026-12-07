#!/usr/bin/env bash
# Stage 30: assemble the disk image from U-Boot and the rootfs.
#
# Layout (512 byte sectors):
#   sector 0..33      protective MBR + primary GPT
#   sector 64..       u-boot-rockchip.bin (where the RK3528 boot ROM looks)
#   16 MiB..end       partition 1, ext4 root (also holds /boot)
set -euo pipefail

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
load_config
require_root image

require_cmds sfdisk:fdisk losetup:mount mkfs.ext4:e2fsprogs xz:xz-utils blkid:util-linux

[[ -s "${UBOOT_BIN}" ]] || die "${UBOOT_BIN} not found. Run: ./build.sh uboot"
[[ -f "${ROOTFS_STAMP}" ]] || die "no finished rootfs found. Run: sudo ./build.sh rootfs"
ROOT_UUID="$(cat "${ROOTFS_UUID_FILE}")"

UBOOT_SECTOR=64
PART_START_MIB=16
PART_START_BYTES=$((PART_START_MIB * 1024 * 1024))
# The backup GPT needs the last 33 sectors; keep the last MiB free.
PART_SIZE_BYTES=$(((IMAGE_SIZE_MB - PART_START_MIB - 1) * 1024 * 1024))

uboot_size="$(stat -c %s "${UBOOT_BIN}")"
((UBOOT_SECTOR * 512 + uboot_size <= PART_START_BYTES)) ||
    die "U-Boot (${uboot_size} bytes) does not fit in front of the first partition"

rootfs_kb="$(du -sk --one-file-system "${ROOTFS_DIR}" | cut -f1)"
((rootfs_kb * 1024 * 12 / 10 < PART_SIZE_BYTES)) ||
    die "rootfs ($((rootfs_kb / 1024)) MiB) does not fit, increase IMAGE_SIZE_MB (${IMAGE_SIZE_MB})"

IMAGE_NAME="e20c-debian-${SUITE}-$(date -u +%Y%m%d)"
IMAGE="${WORK_DIR}/${IMAGE_NAME}.img"
MNT="${WORK_DIR}/mnt"
LOOP=""

cleanup() {
    local rc=$?
    trap - EXIT INT TERM
    umount_tree "${MNT}"
    if [[ -n "${LOOP}" ]]; then
        losetup -d "${LOOP}" 2>/dev/null || true
    fi
    rmdir "${MNT}" 2>/dev/null || true
    if ((rc != 0)); then
        rm -f "${IMAGE}"
    fi
    exit "${rc}"
}
trap cleanup EXIT INT TERM

log "Creating ${IMAGE_NAME}.img (${IMAGE_SIZE_MB} MiB)"
umount_tree "${MNT}"
rm -f "${IMAGE}"
truncate -s "${IMAGE_SIZE_MB}M" "${IMAGE}"

sfdisk --quiet "${IMAGE}" <<TABLE
label: gpt
first-lba: 34
start=${PART_START_MIB}MiB, size=$((PART_SIZE_BYTES / 1024 / 1024))MiB, type=linux, name=rootfs, attrs=LegacyBIOSBootable
TABLE

log "Writing U-Boot at sector ${UBOOT_SECTOR}"
dd if="${UBOOT_BIN}" of="${IMAGE}" bs=512 seek="${UBOOT_SECTOR}" conv=notrunc status=none

log "Creating the root filesystem"
# Map only the partition, so no partition device nodes are needed.
LOOP="$(losetup --find --show --offset "${PART_START_BYTES}" --sizelimit "${PART_SIZE_BYTES}" "${IMAGE}")"
# orphan_file and metadata_csum_seed are left out: U-Boot has to read this
# filesystem, and its ext4 driver does not know every recent feature.
mkfs.ext4 -q -F -L rootfs -U "${ROOT_UUID}" -O '^orphan_file,^metadata_csum_seed' "${LOOP}"

mkdir -p "${MNT}"
mount "${LOOP}" "${MNT}"
info "copying rootfs"
cp -a "${ROOTFS_DIR}/." "${MNT}/"
sync -f "${MNT}"

info "checking boot files"
conf="${MNT}/boot/extlinux/extlinux.conf"
[[ -s "${conf}" ]] || die "extlinux.conf is missing in the image"
entries=0
while read -r key path _; do
    case "${key}" in
        linux|initrd|fdt)
            [[ -e "${MNT}${path}" ]] || die "extlinux.conf refers to ${path}, which does not exist"
            entries=$((entries + 1))
            ;;
    esac
done <"${conf}"
((entries >= 3)) || die "extlinux.conf has no complete boot entry"
grep -q "root=UUID=${ROOT_UUID}" "${conf}" || die "extlinux.conf does not use root=UUID=${ROOT_UUID}"
[[ "$(blkid -o value -s UUID "${LOOP}")" == "${ROOT_UUID}" ]] || die "filesystem UUID mismatch"

umount "${MNT}"
e2fsck -fn "${LOOP}" >/dev/null || die "filesystem check failed"
losetup -d "${LOOP}"
LOOP=""
rmdir "${MNT}"

log "Compressing"
mkdir -p "${OUT_DIR}"
xz -T0 -6 --stdout "${IMAGE}" >"${OUT_DIR}/${IMAGE_NAME}.img.xz.part"
mv "${OUT_DIR}/${IMAGE_NAME}.img.xz.part" "${OUT_DIR}/${IMAGE_NAME}.img.xz"
rm -f "${IMAGE}"
(cd "${OUT_DIR}" && sha256sum "${IMAGE_NAME}.img.xz" >"${IMAGE_NAME}.img.xz.sha256")
if [[ -n "${SUDO_UID:-}" && -n "${SUDO_GID:-}" ]]; then
    chown "${SUDO_UID}:${SUDO_GID}" "${OUT_DIR}" "${OUT_DIR}/${IMAGE_NAME}.img.xz" "${OUT_DIR}/${IMAGE_NAME}.img.xz.sha256"
fi

log "Done"
info "${OUT_DIR}/${IMAGE_NAME}.img.xz ($(du -h "${OUT_DIR}/${IMAGE_NAME}.img.xz" | cut -f1))"
info "$(cat "${OUT_DIR}/${IMAGE_NAME}.img.xz.sha256")"
