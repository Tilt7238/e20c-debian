#!/usr/bin/env bash
# Build a pure Debian image for the Radxa E20C. See README.md.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "${SCRIPT_DIR}/scripts/lib.sh"

usage() {
    cat <<USAGE
Usage: $0 [uboot|rootfs|image|all|clean]...

  uboot    fetch, verify and build U-Boot       (no root needed)
  rootfs   bootstrap and configure the rootfs   (root)
  image    assemble and compress the image      (root)
  all      run the three stages in order        (root, default)
  clean    remove work/ (keeps out/)            (root)
USAGE
}

run_stage() {
    local stage="$1"
    case "${stage}" in
        uboot)
            "${SCRIPT_DIR}/scripts/10-uboot.sh"
            ;;
        rootfs)
            require_root "${stage}"
            "${SCRIPT_DIR}/scripts/20-rootfs.sh"
            ;;
        image)
            require_root "${stage}"
            "${SCRIPT_DIR}/scripts/30-image.sh"
            ;;
        all)
            require_root "${stage}"
            "${SCRIPT_DIR}/scripts/10-uboot.sh"
            "${SCRIPT_DIR}/scripts/20-rootfs.sh"
            "${SCRIPT_DIR}/scripts/30-image.sh"
            ;;
        clean)
            require_root "${stage}"
            umount_tree "${WORK_DIR}"
            rm -rf --one-file-system "${WORK_DIR:?}"
            ;;
        -h|--help|help)
            usage
            ;;
        *)
            usage >&2
            exit 2
            ;;
    esac
}

main() {
    load_config
    (($# > 0)) || set -- all
    local stage
    for stage in "$@"; do
        run_stage "${stage}"
    done
}

main "$@"
