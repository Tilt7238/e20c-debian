#!/usr/bin/env bash
# Offline checks on a built image. Works on a temporary copy, the image in
# out/ is not modified.
#
#   sudo scripts/verify-image.sh [--reinstall-kernel] [image.img.xz]
#
# --reinstall-kernel also reinstalls the kernel package inside the image
# (needs network access) and checks that extlinux.conf is still correct.
set -euo pipefail

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
load_config
require_root verify

REINSTALL=0
IMAGE_XZ=""
for arg in "$@"; do
    case "${arg}" in
        --reinstall-kernel) REINSTALL=1 ;;
        -*) die "unknown option ${arg}" ;;
        *) IMAGE_XZ="${arg}" ;;
    esac
done
if [[ -z "${IMAGE_XZ}" ]]; then
    IMAGE_XZ="$(find "${OUT_DIR}" -maxdepth 1 -name '*.img.xz' -printf '%T@ %p\n' 2>/dev/null | sort -n | tail -n1 | cut -d' ' -f2-)"
fi
[[ -f "${IMAGE_XZ}" ]] || die "no image found, give one as argument"
require_cmds sfdisk:fdisk losetup:mount xz:xz-utils blkid:util-linux
[[ -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]] || die "no binfmt handler for arm64"

IMG="${WORK_DIR}/verify.img"
MNT="${WORK_DIR}/verify-mnt"
LOOP=""
FAILED=0

cleanup() {
    local rc=$?
    trap - EXIT INT TERM
    umount_tree "${MNT}"
    [[ -z "${LOOP}" ]] || losetup -d "${LOOP}" 2>/dev/null || true
    rmdir "${MNT}" 2>/dev/null || true
    rm -f "${IMG}"
    exit "${rc}"
}
trap cleanup EXIT INT TERM

ok()   { printf '  ok    %s\n' "$*"; }
fail() { printf '  FAIL  %s\n' "$*"; FAILED=1; }
check() { local desc="$1"; shift; if "$@" >/dev/null 2>&1; then ok "${desc}"; else fail "${desc}"; fi; }
in_chroot() {
    chroot "${MNT}" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root \
        DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8 ${http_proxy:+http_proxy="${http_proxy}"} "$@"
}

log "Image: ${IMAGE_XZ}"
if [[ -f "${IMAGE_XZ}.sha256" ]]; then
    check "SHA256 file matches" bash -c "cd '$(dirname "${IMAGE_XZ}")' && sha256sum -c '$(basename "${IMAGE_XZ}").sha256'"
fi
mkdir -p "${WORK_DIR}" "${MNT}"
xz -dc "${IMAGE_XZ}" >"${IMG}"

log "Partition table"
sfdisk -d "${IMG}"
start="$(sfdisk -d "${IMG}" | sed -n 's/.*start= *\([0-9]*\).*/\1/p' | head -n1)"
size="$(sfdisk -d "${IMG}" | sed -n 's/.*size= *\([0-9]*\).*/\1/p' | head -n1)"
check "GPT label" bash -c "sfdisk -d '${IMG}' | grep -qx 'label: gpt'"
check "partition 1 starts at 16 MiB (sector 32768)" test "${start}" = 32768

log "U-Boot at sector 64"
# A Rockchip boot image starts with the "RKNS" header magic.
magic="$(dd if="${IMG}" bs=512 skip=64 count=1 status=none | head -c 4)"
check "Rockchip image magic RKNS at sector 64 (found: ${magic})" test "${magic}" = "RKNS"
if [[ -s "${UBOOT_BIN}" ]]; then
    check "sector 64 matches work/u-boot-rockchip.bin" \
        cmp -n "$(stat -c %s "${UBOOT_BIN}")" "${UBOOT_BIN}" "${IMG}" 0 $((64 * 512))
fi
check "U-Boot version string present" bash -c "dd if='${IMG}' bs=1M count=16 status=none | grep -a -q 'U-Boot ${UBOOT_TAG#v}'"

log "Root filesystem"
LOOP="$(losetup --find --show --offset $((start * 512)) --sizelimit $((size * 512)) "${IMG}")"
check "e2fsck clean" e2fsck -fn "${LOOP}"
fs_uuid="$(blkid -o value -s UUID "${LOOP}")"
info "blkid: UUID=${fs_uuid} TYPE=$(blkid -o value -s TYPE "${LOOP}") LABEL=$(blkid -o value -s LABEL "${LOOP}")"
mount "${LOOP}" "${MNT}"

check_boot_files() {
    local conf="${MNT}/boot/extlinux/extlinux.conf" key path _ n=0
    [[ -s "${conf}" ]] || { fail "extlinux.conf exists"; return; }
    ok "extlinux.conf exists"
    while read -r key path _; do
        case "${key}" in
            linux|initrd|fdt)
                n=$((n + 1))
                # Resolve inside the image, the fdt path goes through a symlink.
                if [[ -s "$(chroot "${MNT}" readlink -f "${path}" | sed "s|^|${MNT}|")" ]]; then
                    ok "${key} ${path}"
                else
                    fail "${key} ${path} does not exist"
                fi
                ;;
        esac
    done <"${conf}"
    check "at least one complete boot entry" test "${n}" -ge 3
    check "DTB is ${DTB}" grep -q "fdt .*/${DTB}\$" "${conf}"
    check "command line has console=${CONSOLE} and rootwait" \
        grep -Eq "append .*console=${CONSOLE}.* rootwait" "${conf}"
    check "command line root=UUID matches blkid" grep -q "append root=UUID=${fs_uuid} " "${conf}"
}
check_boot_files
check "fstab root UUID matches blkid" grep -Eq "^UUID=${fs_uuid}[[:space:]]+/[[:space:]]" "${MNT}/etc/fstab"

log "Initramfs modules"
mount -t proc proc "${MNT}/proc"
for initrd in "${MNT}"/boot/initrd.img-*; do
    listing="$(in_chroot lsinitramfs "/boot/$(basename "${initrd}")")"
    while read -r module; do
        if grep -Eq "/${module//[-_]/[-_]}\.ko" <<<"${listing}"; then
            ok "$(basename "${initrd}"): ${module}"
        else
            fail "$(basename "${initrd}"): ${module} missing"
        fi
    done < <(sed -e 's/#.*//' -e '/^[[:space:]]*$/d' "${MNT}/etc/initramfs-tools/modules"; echo dw_mmc; echo ext4)
done

log "Image hygiene"
check "no SSH host keys" bash -c "! compgen -G '${MNT}/etc/ssh/ssh_host_*'"
check "machine-id is empty" test ! -s "${MNT}/etc/machine-id"
check "no apt package cache" bash -c "! compgen -G '${MNT}/var/cache/apt/archives/*.deb'"
check "no apt lists" bash -c "! compgen -G '${MNT}/var/lib/apt/lists/*_Packages*'"
check "no kernel packages on hold" bash -c "[[ -z \"\$(chroot '${MNT}' dpkg --get-selections | grep -w hold)\" ]]"
check "clock seed file for the first boot exists" test -f "${MNT}/var/lib/systemd/timesync/clock"
check "first boot service enabled" test -L "${MNT}/etc/systemd/system/multi-user.target.wants/e20c-firstboot.service"
check "root is the only login account" bash -c "[[ \"\$(awk -F: '\$2 !~ /^[!*]/ {print \$1}' '${MNT}/etc/shadow')\" =~ ^(root)?\$ ]]"
if [[ -s "${MNT}/root/.ssh/authorized_keys" ]]; then
    check "root password locked" bash -c "grep -q '^root:[!*]' '${MNT}/etc/shadow'"
    check "SSH password authentication disabled" grep -q '^PasswordAuthentication no' "${MNT}/etc/ssh/sshd_config.d/10-e20c.conf"
else
    check "root password expired (change forced at first login)" \
        bash -c "[[ \"\$(grep '^root:' '${MNT}/etc/shadow' | cut -d: -f3)\" == 0 ]]"
    check "SSH root login enabled" grep -q '^PermitRootLogin yes' "${MNT}/etc/ssh/sshd_config.d/10-e20c.conf"
fi

if ((REINSTALL)); then
    log "Kernel reinstall test"
    mount -t sysfs -o ro sysfs "${MNT}/sys"
    mount --bind /dev "${MNT}/dev"
    mount --bind /dev/pts "${MNT}/dev/pts"
    mount -t tmpfs tmpfs "${MNT}/run"
    mkdir -p "${MNT}/run/systemd/resolve"
    cp /etc/resolv.conf "${MNT}/run/systemd/resolve/stub-resolv.conf"
    printf '#!/bin/sh\nexit 101\n' >"${MNT}/usr/sbin/policy-rc.d"
    chmod 755 "${MNT}/usr/sbin/policy-rc.d"
    # shellcheck disable=SC2016  # dpkg-query format string, not a shell variable
    kpkg="$(in_chroot dpkg-query -W -f '${Package}\n' 'linux-image-[0-9]*' | head -n1)"
    info "reinstalling ${kpkg}"
    before="$(sha256sum "${MNT}/boot/extlinux/extlinux.conf" | cut -d' ' -f1)"
    # Remove the file to prove that the kernel hooks recreate it.
    rm -f "${MNT}/boot/extlinux/extlinux.conf"
    in_chroot apt-get update -q
    in_chroot apt-get install -y -q --reinstall "${kpkg}"
    check_boot_files
    after="$(sha256sum "${MNT}/boot/extlinux/extlinux.conf" | cut -d' ' -f1)"
    check "extlinux.conf identical after reinstall" test "${before}" = "${after}"
    cat "${MNT}/boot/extlinux/extlinux.conf"
fi

echo
if ((FAILED)); then
    die "verification failed"
fi
log "All checks passed"
