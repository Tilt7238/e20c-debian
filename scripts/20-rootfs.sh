#!/usr/bin/env bash
# Stage 20: bootstrap Debian into work/rootfs and configure it.
set -euo pipefail

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
load_config
require_root rootfs

require_cmds mmdebstrap:mmdebstrap arch-test:arch-test
[[ -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]] ||
    die "no binfmt handler for arm64. Install with: sudo apt install qemu-user-static binfmt-support"
KEYRING=/usr/share/keyrings/debian-archive-keyring.gpg
[[ -f "${KEYRING}" ]] || die "missing ${KEYRING}. Install with: sudo apt install debian-archive-keyring"

if [[ -n "${SSH_PUBKEY_FILE}" ]]; then
    [[ -r "${SSH_PUBKEY_FILE}" ]] || die "SSH_PUBKEY_FILE=${SSH_PUBKEY_FILE} is not readable"
    grep -Eq '^(ssh-|ecdsa-|sk-)' "${SSH_PUBKEY_FILE}" ||
        die "SSH_PUBKEY_FILE=${SSH_PUBKEY_FILE} does not look like an SSH public key"
fi

cleanup() {
    local rc=$?
    trap - EXIT INT TERM
    umount_tree "${ROOTFS_DIR}"
    exit "${rc}"
}
trap cleanup EXIT INT TERM

in_chroot() {
    chroot "${ROOTFS_DIR}" /usr/bin/env -i \
        PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root TERM="${TERM:-dumb}" \
        DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8 \
        ${http_proxy:+http_proxy="${http_proxy}"} \
        "$@"
}

mount_chroot() {
    mount -t proc proc "${ROOTFS_DIR}/proc"
    mount -t sysfs -o ro sysfs "${ROOTFS_DIR}/sys"
    mount --bind /dev "${ROOTFS_DIR}/dev"
    mount --bind /dev/pts "${ROOTFS_DIR}/dev/pts"
    # /etc/resolv.conf is a symlink into /run once systemd-resolved is
    # installed. A throwaway tmpfs provides DNS for the build only.
    mount -t tmpfs -o mode=755 tmpfs "${ROOTFS_DIR}/run"
    mkdir -p "${ROOTFS_DIR}/run/systemd/resolve" "${ROOTFS_DIR}/run/lock"
    cp /etc/resolv.conf "${ROOTFS_DIR}/run/systemd/resolve/stub-resolv.conf"
}

# --- Bootstrap ------------------------------------------------------------

log "Bootstrapping Debian ${SUITE} (arm64) into ${ROOTFS_DIR}"
umount_tree "${ROOTFS_DIR}"
rm -rf --one-file-system "${ROOTFS_DIR:?}" "${ROOTFS_STAMP:?}"
mkdir -p "${WORK_DIR}"

BASE_PACKAGES=(
    systemd-sysv systemd-resolved systemd-timesyncd udev dbus kmod
    initramfs-tools u-boot-menu zstd
    openssh-server ca-certificates nano locales
    iproute2 iputils-ping fdisk e2fsprogs less
)
# shellcheck disable=SC2206  # EXTRA_PACKAGES is a space separated list
BASE_PACKAGES+=(${EXTRA_PACKAGES})

SOURCES=(
    "deb [signed-by=${KEYRING}] ${MIRROR} ${SUITE} main non-free-firmware"
)
case "${SUITE}" in
    sid|unstable) ;;
    *)
        SOURCES+=(
            "deb [signed-by=${KEYRING}] ${MIRROR} ${SUITE}-updates main non-free-firmware"
            "deb [signed-by=${KEYRING}] ${SECURITY_MIRROR} ${SUITE}-security main non-free-firmware"
        )
        ;;
esac
if [[ -n "${KERNEL_SUITE}" && "${KERNEL_SUITE}" != "${SUITE}" ]]; then
    SOURCES+=("deb [signed-by=${KEYRING}] ${MIRROR} ${KERNEL_SUITE} main non-free-firmware")
fi

mmdebstrap \
    --architectures=arm64 \
    --variant=minbase \
    --format=directory \
    --aptopt='APT::Install-Recommends "false"' \
    --include="$(IFS=,; echo "${BASE_PACKAGES[*]}")" \
    "${SUITE}" "${ROOTFS_DIR}" "${SOURCES[@]}"

# --- Configuration that must exist before the kernel is installed ----------

log "Configuring the system"
if [[ -f "${ROOTFS_UUID_FILE}" ]]; then
    ROOT_UUID="$(cat "${ROOTFS_UUID_FILE}")"
else
    ROOT_UUID="$(cat /proc/sys/kernel/random/uuid)"
    echo "${ROOT_UUID}" >"${ROOTFS_UUID_FILE}"
fi
info "root filesystem UUID: ${ROOT_UUID}"

# Files from overlay/ are copied 1:1.
cp -a --no-preserve=ownership "${REPO_DIR}/overlay/." "${ROOTFS_DIR}/"

cat >"${ROOTFS_DIR}/etc/fstab" <<FSTAB
# <file system>  <mount point>  <type>  <options>  <dump>  <pass>
UUID=${ROOT_UUID}  /  ext4  defaults,noatime,errors=remount-ro  0  1
FSTAB

# u-boot-menu regenerates /boot/extlinux/extlinux.conf from this file every
# time a kernel is installed, upgraded or removed.
cat >"${ROOTFS_DIR}/etc/default/u-boot" <<UBOOT
## /etc/default/u-boot - configuration file for u-boot-update(8)
## Written by the e20c-debian image build. Run "u-boot-update" after edits.

U_BOOT_UPDATE="true"
# No "recovery" entries: the menu stays short on the serial console.
U_BOOT_ALTERNATIVES="default"
U_BOOT_DEFAULT="l0"
U_BOOT_PROMPT="1"
U_BOOT_ENTRIES="all"
U_BOOT_TIMEOUT="30"
U_BOOT_ROOT="root=UUID=${ROOT_UUID}"
U_BOOT_PARAMETERS="console=${CONSOLE} rootwait${EXTRA_CMDLINE:+ ${EXTRA_CMDLINE}}"
# Resolved per kernel as /usr/lib/linux-image-<version>/<U_BOOT_FDT>.
U_BOOT_FDT="${DTB}"
UBOOT

rm -f "${ROOTFS_DIR:?}/etc/apt/sources.list"
{
    suites="${SUITE}"
    case "${SUITE}" in sid|unstable) ;; *) suites+=" ${SUITE}-updates" ;; esac
    if [[ -n "${KERNEL_SUITE}" && "${KERNEL_SUITE}" != "${SUITE}" ]]; then
        suites+=" ${KERNEL_SUITE}"
    fi
    cat <<SRC
Types: deb
URIs: ${MIRROR}
Suites: ${suites}
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
SRC
    case "${SUITE}" in
        sid|unstable) ;;
        *)
            cat <<SRC

Types: deb
URIs: ${SECURITY_MIRROR}
Suites: ${SUITE}-security
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
SRC
            ;;
    esac
} >"${ROOTFS_DIR}/etc/apt/sources.list.d/debian.sources"

echo "${TARGET_HOSTNAME}" >"${ROOTFS_DIR}/etc/hostname"
cat >"${ROOTFS_DIR}/etc/hosts" <<HOSTS
127.0.0.1       localhost
127.0.1.1       ${TARGET_HOSTNAME}

::1             localhost ip6-localhost ip6-loopback
ff02::1         ip6-allnodes
ff02::2         ip6-allrouters
HOSTS

[[ -f "${ROOTFS_DIR}/usr/share/zoneinfo/${TIMEZONE}" ]] || die "unknown TIMEZONE=${TIMEZONE}"
ln -sfn "/usr/share/zoneinfo/${TIMEZONE}" "${ROOTFS_DIR}/etc/localtime"
echo "${TIMEZONE}" >"${ROOTFS_DIR}/etc/timezone"

# --- Kernel and firmware --------------------------------------------------

mount_chroot
# Do not start services inside the chroot.
printf '#!/bin/sh\nexit 101\n' >"${ROOTFS_DIR}/usr/sbin/policy-rc.d"
chmod 755 "${ROOTFS_DIR}/usr/sbin/policy-rc.d"

log "Installing kernel and firmware${KERNEL_SUITE:+ from ${KERNEL_SUITE}}"
kernel_from="${KERNEL_SUITE:+/${KERNEL_SUITE}}"
in_chroot apt-get update -q
in_chroot apt-get install -y -q --no-install-recommends \
    "linux-image-arm64${kernel_from}" "firmware-realtek${kernel_from}"

log "Generating locale ${LOCALE}"
charset="${LOCALE##*.}"
[[ "${charset}" != "${LOCALE}" ]] || die "LOCALE must include a charset, for example en_US.UTF-8"
echo "${LOCALE} ${charset}" >"${ROOTFS_DIR}/etc/locale.gen"
in_chroot locale-gen
in_chroot update-locale "LANG=${LOCALE}"

# --- Root account and SSH -------------------------------------------------

# root is the only account. No other user is created.
if [[ -n "${SSH_PUBKEY_FILE}" ]]; then
    info "SSH key login only, root password locked"
    install -d -m 700 "${ROOTFS_DIR}/root/.ssh"
    install -m 600 "${SSH_PUBKEY_FILE}" "${ROOTFS_DIR}/root/.ssh/authorized_keys"
    in_chroot passwd --lock root >/dev/null
    cat >"${ROOTFS_DIR}/etc/ssh/sshd_config.d/10-e20c.conf" <<SSHD
# Key-only login (the image was built with SSH_PUBKEY_FILE).
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
SSHD
else
    [[ -n "${ROOT_PASSWORD}" ]] || die "ROOT_PASSWORD is empty and SSH_PUBKEY_FILE is not set"
    info "root login with the placeholder password, change forced at first login"
    printf 'root:%s\n' "${ROOT_PASSWORD}" | in_chroot chpasswd
    # Expire it, so it has to be changed at first login (console or SSH).
    in_chroot chage --lastday 0 root
    cat >"${ROOTFS_DIR}/etc/ssh/sshd_config.d/10-e20c.conf" <<SSHD
# root is the only account and logs in with a password.
PermitRootLogin yes
SSHD
fi

# --- Services and boot files ----------------------------------------------

log "Enabling services"
in_chroot systemctl enable systemd-networkd.service systemd-resolved.service \
    systemd-timesyncd.service ssh.service e20c-firstboot.service
ln -sfn ../run/systemd/resolve/stub-resolv.conf "${ROOTFS_DIR}/etc/resolv.conf"

# The kernel hooks already built the initramfs and extlinux.conf with the
# configuration written above. Regenerate the menu once more so a failure
# shows up here and not on the first kernel update.
log "Generating extlinux.conf"
in_chroot u-boot-update

# The board has no battery backed clock. systemd starts the clock at the
# time stamp of this file, so the first boot begins at the build time
# instead of at systemd's release date. Without it, apt rejects the archive
# signatures as "not live" until NTP has set the time.
in_chroot install -d -o systemd-timesync -g systemd-timesync /var/lib/systemd/timesync
in_chroot touch /var/lib/systemd/timesync/clock
in_chroot chown systemd-timesync:systemd-timesync /var/lib/systemd/timesync/clock

# --- Cleanup: nothing host- or build-specific may stay in the image ---------

log "Cleaning up"
rm -f "${ROOTFS_DIR:?}/usr/sbin/policy-rc.d"
in_chroot apt-get clean
umount_tree "${ROOTFS_DIR}"
find "${ROOTFS_DIR:?}/var/lib/apt/lists" "${ROOTFS_DIR:?}/tmp" "${ROOTFS_DIR:?}/var/tmp" -mindepth 1 -delete
find "${ROOTFS_DIR:?}/var/cache/apt" -name '*.bin' -delete
find "${ROOTFS_DIR:?}/etc/ssh" -name 'ssh_host_*' -delete
: >"${ROOTFS_DIR}/etc/machine-id"
rm -f "${ROOTFS_DIR:?}/var/lib/dbus/machine-id" "${ROOTFS_DIR:?}/var/lib/systemd/random-seed" \
    "${ROOTFS_DIR:?}/root/.bash_history"
find "${ROOTFS_DIR:?}/var/log" -type f -exec truncate -s 0 {} +

touch "${ROOTFS_STAMP}"
info "rootfs ready: $(du -sh --one-file-system "${ROOTFS_DIR}" | cut -f1)"
