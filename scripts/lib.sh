#!/usr/bin/env bash
# Shared helpers. Sourced by build.sh and the stage scripts, never executed.

# shellcheck disable=SC2034  # variables are used by the sourcing scripts

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${WORK_DIR:-${REPO_DIR}/work}"
OUT_DIR="${OUT_DIR:-${REPO_DIR}/out}"

DL_DIR="${WORK_DIR}/dl"
UBOOT_SRC_DIR="${WORK_DIR}/u-boot"
UBOOT_BIN="${WORK_DIR}/u-boot-rockchip.bin"
ROOTFS_DIR="${WORK_DIR}/rootfs"
ROOTFS_UUID_FILE="${WORK_DIR}/rootfs.uuid"
ROOTFS_STAMP="${WORK_DIR}/rootfs.done"

log()  { printf '\033[1m==> %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

load_config() {
    # shellcheck source=../config.env
    source "${REPO_DIR}/config.env"
    if [[ -f "${REPO_DIR}/config.local.env" ]]; then
        # shellcheck source=/dev/null
        source "${REPO_DIR}/config.local.env"
    fi
}

require_root() {
    [[ ${EUID} -eq 0 ]] || die "this needs root (loop devices, chroot). Run it with sudo."
}

# require_cmds <command>:<debian package> ...
require_cmds() {
    local missing=() item
    for item in "$@"; do
        command -v "${item%%:*}" >/dev/null 2>&1 || missing+=("${item##*:}")
    done
    if ((${#missing[@]})); then
        die "missing tools. Install with: sudo apt install ${missing[*]}"
    fi
}

sha256_check() {
    local file="$1" expected="$2" actual
    actual="$(sha256sum "${file}" | cut -d' ' -f1)"
    [[ "${actual}" == "${expected}" ]] ||
        die "SHA256 mismatch for ${file}: expected ${expected}, got ${actual}"
}

# Unmount everything below (and including) a directory, deepest first.
umount_tree() {
    local dir="$1" mnt
    [[ -d "${dir}" ]] || return 0
    dir="$(realpath "${dir}")"
    while read -r mnt; do
        umount "${mnt}" 2>/dev/null || umount -l "${mnt}" || true
    done < <(awk -v d="${dir}" '$2 == d || index($2, d "/") == 1 { print $2 }' /proc/self/mounts | sort -r)
}
