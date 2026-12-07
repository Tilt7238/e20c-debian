#!/usr/bin/env bash
# Stage 10: fetch the Rockchip blobs, verify them, build mainline U-Boot.
set -euo pipefail

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
load_config

require_cmds \
    git:git curl:curl make:make bison:bison flex:flex bc:bc swig:swig \
    dtc:device-tree-compiler python3:python3 openssl:openssl \
    "${CROSS_COMPILE}gcc:gcc-aarch64-linux-gnu"
python3 -c 'import setuptools, elftools' 2>/dev/null ||
    die "missing Python modules. Install with: sudo apt install python3-setuptools python3-pyelftools python3-dev"

fetch_blob() {
    local path="$1" sha="$2" dest
    dest="${DL_DIR}/rkbin-${RKBIN_COMMIT:0:12}/$(basename "${path}")"
    if [[ ! -f "${dest}" ]]; then
        info "downloading ${path}" >&2
        mkdir -p "$(dirname "${dest}")"
        curl -fsSL --retry 3 -o "${dest}.part" "${RKBIN_BASE_URL}/${RKBIN_COMMIT}/${path}"
        mv "${dest}.part" "${dest}"
    fi
    sha256_check "${dest}" "${sha}"
    printf '%s\n' "${dest}"
}

log "Fetching Rockchip blobs (rkbin ${RKBIN_COMMIT:0:12})"
mkdir -p "${DL_DIR}"
TPL_FILE="$(fetch_blob "${RKBIN_TPL}" "${RKBIN_TPL_SHA256}")"
BL31_FILE="$(fetch_blob "${RKBIN_BL31}" "${RKBIN_BL31_SHA256}")"
info "TPL  ${TPL_FILE} (SHA256 ok)"
info "BL31 ${BL31_FILE} (SHA256 ok)"

log "Fetching U-Boot ${UBOOT_TAG}"
if [[ ! -d "${UBOOT_SRC_DIR}/.git" ]]; then
    rm -rf "${UBOOT_SRC_DIR}"
    git init -q "${UBOOT_SRC_DIR}"
    git -C "${UBOOT_SRC_DIR}" remote add origin "${UBOOT_REPO}"
fi
git -C "${UBOOT_SRC_DIR}" remote set-url origin "${UBOOT_REPO}"
if [[ "$(git -C "${UBOOT_SRC_DIR}" rev-parse -q --verify HEAD 2>/dev/null || true)" != "${UBOOT_COMMIT}" ]]; then
    git -C "${UBOOT_SRC_DIR}" fetch -q --depth 1 origin "refs/tags/${UBOOT_TAG}:refs/tags/${UBOOT_TAG}"
    git -C "${UBOOT_SRC_DIR}" checkout -q -f "${UBOOT_TAG}"
fi
actual="$(git -C "${UBOOT_SRC_DIR}" rev-parse HEAD)"
[[ "${actual}" == "${UBOOT_COMMIT}" ]] ||
    die "U-Boot ${UBOOT_TAG} is at ${actual}, expected ${UBOOT_COMMIT}"
[[ -f "${UBOOT_SRC_DIR}/configs/${UBOOT_DEFCONFIG}" ]] ||
    die "${UBOOT_DEFCONFIG} does not exist in U-Boot ${UBOOT_TAG}"

log "Building U-Boot (${UBOOT_DEFCONFIG})"
# Use the commit date as build timestamp so the binary is reproducible.
SOURCE_DATE_EPOCH="$(git -C "${UBOOT_SRC_DIR}" log -1 --format=%ct)"
export SOURCE_DATE_EPOCH
git -C "${UBOOT_SRC_DIR}" clean -q -fdx
make_uboot() {
    make -C "${UBOOT_SRC_DIR}" -s -j"$(nproc)" \
        CROSS_COMPILE="${CROSS_COMPILE}" \
        ROCKCHIP_TPL="${TPL_FILE}" BL31="${BL31_FILE}" "$@"
}
make_uboot "${UBOOT_DEFCONFIG}"
make_uboot

[[ -s "${UBOOT_SRC_DIR}/u-boot-rockchip.bin" ]] || die "build did not produce u-boot-rockchip.bin"
cp "${UBOOT_SRC_DIR}/u-boot-rockchip.bin" "${UBOOT_BIN}"
info "$(basename "${UBOOT_BIN}"): $(stat -c %s "${UBOOT_BIN}") bytes, SHA256 $(sha256sum "${UBOOT_BIN}" | cut -d' ' -f1)"
