# e20c-debian

> **AI disclaimer:** The code and documentation in this repository were
> written with an AI coding assistant, directed and tested on real
> hardware by a human. Review the scripts before you run them as root, and
> use the images at your own risk.

A reproducible build system for a minimal, pure Debian arm64 image for the
**Radxa E20C** (Rockchip RK3528).

- Kernel and userland come only from the official Debian archive.
- The bootloader is mainline U-Boot, built from a pinned release tag.
- No Armbian, no Radxa repositories, no vendor kernel, no package holds.

The installed system is maintained like any other Debian machine:
`apt full-upgrade` updates everything, the kernel included, and the board
still boots afterwards. The kernel is an ordinary Debian package, and
Debian's own `u-boot-menu` hook rewrites the boot menu every time a kernel
is installed or removed. Vendor and Armbian images instead boot a kernel
and boot scripts that live outside the distribution, where an update on
either side can leave the board unbootable.

> **Status: works on hardware.** Tested on a Radxa E20C without eMMC (1 GB
> RAM) from a microSD card: boot, both Ethernet ports with DHCP, USB
> storage, first boot service, login and repeated reboots. A real kernel
> version upgrade has not happened yet. See
> [Known limitations](#known-limitations).

## Hardware support

Expected status with the default configuration (Debian 13 "trixie", kernel
7.3 from trixie-backports), derived from the mainline device tree and the
Debian kernel configuration. Details and sources are in
[docs/upstream-status.md](docs/upstream-status.md).

| Function | Mainline since | Expected | Tested on hardware |
| --- | --- | --- | --- |
| Serial console (USB-C debug port, 1500000 8N1) | 6.13 | yes | yes |
| eMMC | 6.15 | yes | no (test board has none) |
| LEDs, user button | 6.15 | yes | drivers load, function not checked |
| microSD | 6.16 | yes | yes (UHS-I SDR104) |
| Ethernet, onboard GMAC | 6.16 | yes | yes (`end0`, 1 Gbit/s, DHCP) |
| Ethernet, PCIe Realtek controller | 6.19 | yes | yes (`enp1s0`, 1 Gbit/s, DHCP) |
| USB 2.0 host port | 7.2 | yes | yes (USB storage) |
| USB-C port as USB device (gadget) | 7.2 | yes | no |
| CPU frequency scaling | 6.18 | yes | cpufreq driver active |
| Temperature sensor | not in mainline DTS | no | no |

The board has no display output. The only console is the UART.

## Prerequisites

A Debian 13 (or similar) x86_64 host with root access. The image is cross
built; arm64 programs in the target run through QEMU user emulation.

```bash
sudo apt install git curl make gcc gcc-aarch64-linux-gnu bison flex bc swig \
    device-tree-compiler python3-dev python3-setuptools python3-pyelftools \
    libssl-dev libgnutls28-dev uuid-dev openssl \
    mmdebstrap arch-test qemu-user-static binfmt-support debian-archive-keyring \
    fdisk e2fsprogs xz-utils
```

About 6 GB of free disk space and Internet access are needed.

## Build

```bash
sudo ./build.sh
```

This runs three stages. Each can also be run on its own:

| Command | Stage | Root |
| --- | --- | --- |
| `./build.sh uboot` | Download and verify the Rockchip blobs, build U-Boot | no |
| `sudo ./build.sh rootfs` | Bootstrap Debian with `mmdebstrap`, configure it | yes |
| `sudo ./build.sh image` | Partition, write U-Boot, copy the rootfs, compress | yes |
| `sudo ./build.sh all` | All of the above (default) | yes |
| `sudo ./build.sh clean` | Remove `work/` | yes |

Results:

```
out/e20c-debian-<suite>-<date>.img.xz
out/e20c-debian-<suite>-<date>.img.xz.sha256
```

Intermediate files are kept in `work/`. A second run needs no manual
cleanup. The rootfs stage takes a while because the arm64 package scripts
run under emulation.

## Prebuilt images and releases

`.github/workflows/build.yml` builds the image on GitHub Actions with the
default configuration:

- **Run workflow** (manual start on the Actions page): the image is
  attached to the workflow run as an artifact.
  Fill in the `release_tag` field (for example `v1.0.0`) to also publish
  it as a GitHub release; the tag is created on the commit that was built.
- **Push a tag** that starts with `v`: the image is also published as a
  GitHub release.

```bash
git tag v1.0.0
git push origin v1.0.0
```

Released images use the public placeholder password, see
[First login](#first-login).

## Configuration

Defaults are in `config.env`. To change them, create `config.local.env` in
the repository root and set only the variables you want to override. That
file is ignored by git.

```bash
# config.local.env
TARGET_HOSTNAME="router"
TIMEZONE="Europe/Berlin"
SSH_PUBKEY_FILE="/path/to/id_ed25519.pub"
EXTRA_PACKAGES="htop tcpdump"
```

| Variable | Default | Meaning |
| --- | --- | --- |
| `SUITE` | `trixie` | Debian suite for the userland |
| `KERNEL_SUITE` | `trixie-backports` | Suite the kernel and `firmware-realtek` are installed from. Empty: use `SUITE` |
| `MIRROR` | `http://deb.debian.org/debian` | Debian mirror, used for the build and in the image |
| `SECURITY_MIRROR` | `http://security.debian.org/debian-security` | Security mirror |
| `EXTRA_PACKAGES` | empty | Space separated list of additional packages |
| `TARGET_HOSTNAME` | `e20c` | Hostname |
| `ROOT_PASSWORD` | `e20c` | Placeholder password of `root`, expired at build time. See [First login](#first-login) |
| `TIMEZONE` | `UTC` | Time zone, a name below `/usr/share/zoneinfo` |
| `LOCALE` | `en_US.UTF-8` | System locale, must include the charset |
| `SSH_PUBKEY_FILE` | empty | SSH public key file for `root`; disables password login. See [First login](#first-login) |
| `DTB` | `rockchip/rk3528-radxa-e20c.dtb` | Device tree, relative to the kernel's DTB directory |
| `CONSOLE` | `ttyS0,1500000` | Kernel console |
| `EXTRA_CMDLINE` | `clk_ignore_unused pd_ignore_unused` | Additional kernel command line parameters. The defaults are required, see [Known limitations](#known-limitations) |
| `IMAGE_SIZE_MB` | `2048` | Image size. The root filesystem grows to the card size on first boot |
| `UBOOT_REPO`, `UBOOT_TAG`, `UBOOT_COMMIT` | `v2026.10` | U-Boot source, release tag, and the commit that tag must resolve to |
| `UBOOT_DEFCONFIG` | `radxa-e20c-rk3528_defconfig` | U-Boot board configuration |
| `CROSS_COMPILE` | `aarch64-linux-gnu-` | Cross compiler prefix |
| `RKBIN_BASE_URL`, `RKBIN_COMMIT` | see `config.env` | Source and pinned commit of the Rockchip blobs |
| `RKBIN_TPL`, `RKBIN_TPL_SHA256` | DDR init v1.14 | DDR init blob, path in rkbin and expected SHA256 |
| `RKBIN_BL31`, `RKBIN_BL31_SHA256` | BL31 v1.21 | BL31 blob, path in rkbin and expected SHA256 |

The environment variables `WORK_DIR` and `OUT_DIR` move the `work/` and
`out/` directories.

Files below `overlay/` are copied 1:1 into the root filesystem.

## Flashing

```bash
sudo scripts/flash.sh out/e20c-debian-trixie-<date>.img.xz /dev/sdX
```

The script verifies the checksum, shows the target device with model, size
and existing partitions, refuses disks that are mounted or that hold the
running system, and writes only after you type the device name.

Manually:

```bash
xz -dc out/e20c-debian-trixie-<date>.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
```

## First login

`root` is the only account. SSH is enabled.

**Default (no `SSH_PUBKEY_FILE`):** log in as `root` with the placeholder
password `e20c` (`ROOT_PASSWORD`), over SSH or on the serial console. The
password is stored as expired, so the system makes you choose a new one
at the first login; over SSH the connection then closes and you log in
again with the new password.

The placeholder is public. Until you have changed it, anyone who can reach
the board on the network can take it over, so do the first login on a
trusted network and before exposing the board to the Internet.

**With `SSH_PUBKEY_FILE` set:** the key is installed for `root`, SSH
accepts keys only and the root password is locked. Because there is no
password, you cannot log in on the serial console until you set one with
`passwd`.

On the first boot a one-time service grows the root partition and
filesystem to the size of the card and generates the SSH host keys. The
image contains no host keys and an empty machine-id, so every flashed card
gets its own.

## Network

`systemd-networkd` runs DHCP on every Ethernet interface whose name starts
with `en`. Interface names, confirmed on hardware:

| Port | Controller | Name |
| --- | --- | --- |
| Onboard GMAC (Motorcomm YT8531 PHY) | `ethernet0` alias in the device tree | `end0` |
| PCIe Realtek RTL8111H | PCI device 01:00.0 | `enp1s0` |

DNS is handled by `systemd-resolved`, time by `systemd-timesyncd`.

The board has no battery backed clock, so after power-on the time is in
the past until NTP has set it over the network. **Wait for the time
synchronization before running `apt update`**, otherwise apt rejects the
archive signatures as "not live":

```bash
timedatectl
```

Continue when it shows `System clock synchronized: yes`. This usually
takes a few seconds once an Ethernet cable with Internet access is
connected.

## Serial console

Connect a USB cable to the USB-C debug port. The board's USB-serial
converter shows up on the host as `/dev/ttyUSB0` or `/dev/ttyACM0`.

```bash
sudo apt install tio
tio -b 1500000 /dev/ttyUSB0
```

Settings: 1500000 baud, 8N1, no flow control. U-Boot, the boot menu and the
kernel all use this console.

## Kernel updates

Nothing is held back. `apt update && apt full-upgrade` installs
new kernels like any other package:

1. The kernel package's hooks build a new initramfs.
2. The `u-boot-menu` hook rewrites `/boot/extlinux/extlinux.conf` from
   `/etc/default/u-boot`. That file holds the kernel command line
   (`root=UUID=... console=ttyS0,1500000 rootwait clk_ignore_unused pd_ignore_unused`) and the device tree
   name. The device tree path is resolved for each kernel version, so each
   menu entry uses the DTB shipped with its own kernel.
3. U-Boot reads `extlinux.conf` on the next boot and starts the newest
   kernel after 3 seconds. Older kernels stay in the menu and can be
   selected on the serial console if a new one fails.

Modules needed to reach the root filesystem are listed in
`/etc/initramfs-tools/modules`.

With the default configuration the kernel comes from trixie-backports and
follows new upstream kernel series as they are uploaded there. To change
boot parameters, edit `/etc/default/u-boot` and run `u-boot-update`.

U-Boot itself is not a package and is not updated by apt. To update it,
build a new `u-boot-rockchip.bin` and write it to sector 64 of the boot
medium:

```bash
sudo dd if=work/u-boot-rockchip.bin of=/dev/sdX seek=64 conv=notrunc,fsync
```

## Image layout

| Offset | Content |
| --- | --- |
| Sector 0 to 33 | Protective MBR and GPT |
| Sector 64 | `u-boot-rockchip.bin` (TPL, SPL, BL31, U-Boot) |
| 16 MiB | Partition 1, ext4, label `rootfs`, contains `/boot` |

A single partition is enough because U-Boot reads ext4 directly. The
filesystem is created without the `orphan_file` and `metadata_csum_seed`
features to stay within what U-Boot's ext4 driver understands.

## Verification

`scripts/verify-image.sh` runs offline checks against a built image, on a
temporary copy:

```bash
sudo scripts/verify-image.sh                      # newest image in out/
sudo scripts/verify-image.sh --reinstall-kernel   # also reinstall the kernel package
```

It checks:

- partition table and U-Boot signature at sector 64
- `extlinux.conf` exists; kernel, initrd and DTB it refers to exist; the
  UUID in the command line and in `/etc/fstab` matches the filesystem
- the initramfs contains the modules listed above
- the image contains no SSH host keys, machine-id or apt cache
- with `--reinstall-kernel`: after deleting `extlinux.conf` and
  reinstalling the kernel package in a chroot, the file is recreated
  identically by the package hooks

## Known limitations

- **Not yet tested on hardware:** an `apt full-upgrade` that installs a
  new kernel version (none was available at test time; reinstalling the
  current kernel package on the board was tested and works), LEDs and
  buttons, the USB-C port in device mode, and eMMC (the test board has
  none).
- **`clk_ignore_unused pd_ignore_unused` are required.** Without them the
  Debian 7.3.4 kernel stops right after its init phase, when it disables
  unused clocks and power domains. The kernel also logs a warning from
  `rockchip-pm-domain` at boot. This is a kernel issue on this board, not
  yet narrowed down to one of the two parameters or reported upstream. The
  cost is slightly higher idle power consumption.
- **Closed boot blobs.** RK3528 has no open DDR init and no mainline
  Trusted Firmware-A support. Two Rockchip binaries are part of the
  bootloader. See [Licenses](#licenses).
- **Backports kernel.** It has no Debian security team coverage, and a new
  kernel series can bring regressions for a young platform. Keep the
  previous kernel installed until the new one has booted.
- **Boot order with eMMC.** The RK3528 boot ROM is expected to try eMMC
  before SD. If the eMMC holds a vendor bootloader, that one may start
  instead of the U-Boot on the SD card. Untested, the test board has no
  eMMC. See [Troubleshooting](#troubleshooting).
- No thermal sensor support in the mainline device tree yet.

## eMMC installation

Not automated and not yet tested. The intended procedure, once the system
runs from SD:

1. Copy the image file to the running system.
2. Write it to the eMMC: `xz -dc image.img.xz | dd of=/dev/mmcblk0 bs=4M conv=fsync`
   (check with `lsblk` which device is the eMMC; it has `boot0`/`boot1`
   sub-devices).
3. The SD card and the eMMC now carry the same filesystem UUID. Remove the
   SD card before booting from eMMC.

## Troubleshooting

Always look at the serial console first. Without it there is no way to see
why the board does not boot.

| Symptom | Likely cause and what to do |
| --- | --- |
| No serial output at all | Wrong baud rate (must be 1500000), wrong port, or the boot ROM found no bootloader. Re-flash and check the card |
| Vendor U-Boot banner instead of mainline `U-Boot 2026.10` | The boot ROM started the bootloader on the eMMC. Hold the maskrom button while powering on, or erase the bootloader on the eMMC |
| U-Boot starts but finds no `extlinux.conf` | Run `ls mmc 1:1 /boot/extlinux` at the U-Boot prompt. If the filesystem cannot be read, U-Boot does not support one of its ext4 features |
| U-Boot cannot load the DTB | The `fdt` path goes through a symlink (`/usr/lib/linux-image-<version>`). Check with `ls mmc 1:1 /usr/lib/` |
| Kernel output stops after `evm: HMAC attrs` | `clk_ignore_unused pd_ignore_unused` is missing from the kernel command line. Check `/etc/default/u-boot` |
| Kernel starts, then waits forever for the root device | A storage or regulator module is missing in the initramfs. Compare `lsinitramfs /boot/initrd.img-<version>` with `/etc/initramfs-tools/modules` |
| No network | Check `networkctl` and `ip link` for the interface names; the configuration matches `en*` |

## Licenses

The build scripts and configuration files in this repository are released
under the MIT license, see [LICENSE](LICENSE).

This repository does not contain or redistribute any third-party binaries.
They are downloaded at build time and keep their own licenses:

- **Rockchip blobs** (`rk3528_ddr_*.bin`, `rk3528_bl31_*.elf`) are fetched
  from <https://github.com/rockchip-linux/rkbin> at a pinned commit and
  verified by SHA256. They are proprietary binaries under the license in
  that repository's `LICENSE` file, which allows use and distribution but
  forbids reverse engineering. An image built with this project contains
  them.
- **U-Boot** is licensed under GPL-2.0-or-later.
- **Debian packages** carry their individual licenses; see
  `/usr/share/doc/*/copyright` in the image. `firmware-realtek` is from
  Debian's `non-free-firmware` section.

If you distribute a built image, you are responsible for complying with
these licenses.
