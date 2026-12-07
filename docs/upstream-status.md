# Upstream status for the Radxa E20C (RK3528)

Snapshot date: 2026-12-07. Everything below was read from the upstream
sources and from the Debian archive on that date, not from memory. Re-check
before changing any pinned version.

## 1. U-Boot

| Item | Finding |
| --- | --- |
| Latest release | `v2026.10` (`v2027.01-rc2` is in progress) |
| Board defconfig | `configs/radxa-e20c-rk3528_defconfig` exists in `v2026.10` |
| Default DTB | `rockchip/rk3528-radxa-e20c.dtb` (`CONFIG_DEFAULT_FDT_FILE`), taken from the kernel tree via `OF_UPSTREAM` |
| Console | `CONFIG_BAUDRATE=1500000`, UART0 |
| Boot flow | `BOOTSTD_FULL`, so `extlinux/extlinux.conf` is found by standard boot |
| SPL boot order | `same-as-spl`, then SD (`sdmmc`), then eMMC (`sdhci`) |
| Drivers enabled | dw_mmc (SD), SDHCI (eMMC), GMAC (`DWC_ETH_QOS_ROCKCHIP`), USB (EHCI, DWC3 gadget, RockUSB) |
| Load addresses | `kernel_addr_r=0x02000000`, `fdt_addr_r=0x12000000`, `ramdisk_addr_r=0x12180000` (256 MiB of room for the kernel; the Debian image is about 52 MiB) |
| Output | `u-boot-rockchip.bin`, written at sector 64 (per `doc/board/rockchip/rockchip.rst`) |

### Required blobs

Mainline Trusted Firmware-A has no RK3528 platform (`plat/rockchip/rk3528`
does not exist), and U-Boot has no open DDR init for this SoC. Two closed
blobs from `github.com/rockchip-linux/rkbin` are therefore mandatory:

| Purpose | Variable | Named in U-Boot v2026.10 docs | Current in rkbin |
| --- | --- | --- | --- |
| DDR init (TPL) | `ROCKCHIP_TPL` | `rk3528_ddr_1056MHz_v1.10.bin` | `bin/rk35/rk3528_ddr_1056MHz_v1.14.bin` |
| BL31 | `BL31` | `rk3528_bl31_v1.18.elf` | `bin/rk35/rk3528_bl31_v1.21.elf` |

rkbin `master` is at commit `3e288fe814e059dd06833495f845cab04ac20a5c`
(2026-06-26). SHA256 at that commit:

```
ab0b30d59e81b8a14ec6f45316d1dd9befc23fae02372a989ec63c90a4790bab  bin/rk35/rk3528_bl31_v1.21.elf
a4a6d866f789d0c063334e4863ac7b4ed11bcdc735ea48fe3c0200575592edf8  bin/rk35/rk3528_ddr_1056MHz_v1.14.bin
```

BL32 (OP-TEE) is optional and not used. The rkbin `LICENSE` permits use,
copying and distribution of the binaries but forbids reverse engineering;
it is not a free software license. The blobs are fetched at build time and
are not committed here.

## 2. Mainline kernel

`arch/arm64/boot/dts/rockchip/rk3528-radxa-e20c.dts` was compared across
release tags. The file in `v7.3` is identical to current `master`.

| Function | Works from | Notes |
| --- | --- | --- |
| Board DTS, UART console | 6.13 | Not present in 6.12 at all |
| eMMC (`sdhci`), LEDs, user button, maskrom button (SARADC) | 6.15 | |
| SD card (`sdmmc`), GMAC Ethernet (`gmac1`), CPU supply via PWM regulator, I2C EEPROM | 6.16 | |
| GPU (Mali-450, lima) | 6.17 | No display output on this board |
| PCIe and the PCIe-attached Realtek NIC (r8169) | 6.19 | `combphy` node arrived in 6.18, `pcie` in 6.19 |
| OTP | 7.1 | |
| USB 2.0 host (EHCI/OHCI), USB-C port in peripheral mode | 7.2 | |

A fully supported board therefore needs **Linux 7.2 or later**. For a
headless router with both Ethernet ports, 6.19 is the minimum.

Not described in the DTS: thermal sensor (TSADC), and anything not listed
above.

## 3. Debian

| Suite | `linux-image-arm64` | `firmware-realtek` | `u-boot-menu` |
| --- | --- | --- | --- |
| trixie | 6.12.117-1 (security: 6.12.118-1) | 20250410-2 | 4.2.4 |
| trixie-backports | 7.3.4-1~bpo13+1 | 20260916-1~bpo13+1 | (uses trixie's) |
| forky | 7.3.6-1 | 20261019-1 | 4.2.4 |
| sid | 7.3.7-1 | | 4.2.4 |

The trixie kernel (6.12) has no device tree for this board and cannot be
used. Debian's own `u-boot-rockchip` (2025.01) has no E20C target, which is
why U-Boot is built from source.

### Kernel config of 7.3.4-1~bpo13+1 (arm64)

Read from the `config` file shipped in `linux-base-7.3.4+deb13-arm64`.
`rk3528-radxa-e20c.dtb` is shipped in that package.

| Function | Option | Value |
| --- | --- | --- |
| SoC | `ARCH_ROCKCHIP`, `CLK_RK3528`, `PINCTRL_ROCKCHIP`, `ROCKCHIP_PM_DOMAINS` | y |
| Console | `SERIAL_8250_DW`, `SERIAL_8250_CONSOLE` | y |
| GPIO | `GPIO_ROCKCHIP` | **m** |
| SD | `MMC_DW`, `MMC_DW_ROCKCHIP` | **m** |
| eMMC | `MMC_SDHCI_OF_DWCMSHC` | **m** |
| Block layer | `MMC_BLOCK` | y |
| Root filesystem | `EXT4_FS` | **m** |
| Regulators | `REGULATOR_FIXED_VOLTAGE`, `REGULATOR_GPIO`, `REGULATOR_PWM` | **m** |
| PWM | `PWM_ROCKCHIP` | **m** |
| IO domains | `ROCKCHIP_IODOMAIN` | m |
| GMAC | `STMMAC_ETH`, `STMMAC_PLATFORM`, `DWMAC_ROCKCHIP` | m |
| GMAC PHY | `MOTORCOMM_PHY`, `REALTEK_PHY` | m |
| PCIe | `PCIE_ROCKCHIP_DW_HOST` | y |
| PCIe PHY | `PHY_ROCKCHIP_NANENG_COMBO_PHY` | m |
| PCIe NIC | `R8169` | m |
| USB | `PHY_ROCKCHIP_INNO_USB2`, `USB_EHCI_HCD_PLATFORM`, `USB_OHCI_HCD_PLATFORM`, `USB_DWC3`, `USB_STORAGE` | m |
| LEDs, buttons | `LEDS_GPIO`, `LEDS_TRIGGER_NETDEV`, `KEYBOARD_GPIO`, `KEYBOARD_ADC`, `ROCKCHIP_SARADC` | m (`LEDS_TRIGGER_HEARTBEAT` y) |
| Misc | `I2C_RK3X`, `EEPROM_AT24`, `NVMEM_ROCKCHIP_OTP`, `DRM_LIMA`, `DW_WATCHDOG` | m |
| SCMI | `ARM_SCMI_PROTOCOL`, `ARM_SCMI_TRANSPORT_SMC`, `COMMON_CLK_SCMI`, `RESET_SCMI` | y |

All required hardware support is enabled. The options marked in bold are
modules on the path to the root filesystem, so they must be in the
initramfs: `gpio-rockchip`, `dw_mmc-rockchip`, `sdhci-of-dwcmshc`, `fixed`,
`gpio-regulator`, `pwm-regulator`, `pwm-rockchip`, `io-domain`, `ext4`.
These are listed explicitly in `/etc/initramfs-tools/modules` rather than
relying on the `MODULES=most` heuristics.

### Kernel packaging change

Since 6.19 the Debian kernel is split into several packages, and files
moved:

- `linux-image-<ver>` is a small package holding only maintainer scripts.
- `linux-binary-<ver>` ships `/usr/lib/modules/<ver>/vmlinuz`.
- `linux-base-<ver>` ships `config`, `System.map` and the DTBs in
  `/usr/lib/modules/<ver>/dtb/`.
- `linux-modules-<ver>` ships the modules.

Compatibility is kept by `linux-base` (>= 4.17, a pre-dependency, pulled
from backports): its hook `/usr/share/kernel/postinst.d/00-legacy-boot`
copies the kernel to `/boot/vmlinuz-<ver>`, and
`/usr/lib/linux-image-<ver>` is a symlink to the DTB directory. With both
in place, `u-boot-menu` 4.2.4 still finds the kernel and DTB at the paths it
expects. The kernel is an uncompressed arm64 `Image`, which U-Boot boots
directly.

## 4. Decision

**Debian 13 (trixie) with the kernel and `firmware-realtek` from
trixie-backports**, mainline U-Boot `v2026.10`, rkbin pinned to the commit
above.

- Backports 7.3 covers every function in the hardware table. Forky offers
  no newer kernel series, so there is no hardware reason to use testing.
- Userland stays on a stable release with security support.
- Kernel packages installed from backports are upgraded from backports by
  `apt full-upgrade` without pinning or holds.

Costs of this choice:

- Backports follows each new upstream series (7.4, 7.5, ...) and has no
  security-team coverage. Fixes arrive with the next upload.
- A new kernel series can regress a young platform. Mitigation: all
  installed kernels stay in the U-Boot menu, so the previous one can be
  selected on the serial console.

## 5. Hardware test results

First boot on a Radxa E20C (RK3528A, 1 GB LPDDR4, no eMMC) from a 32 GB
microSD card, 2026-12-07, with the versions above.

Working:

- DDR init v1.14, BL31 v1.21 and U-Boot 2026.10 start from SD.
- U-Boot reads the ext4 root filesystem, finds `extlinux.conf`, and loads
  the DTB through the `/usr/lib/linux-image-<version>` symlink.
- SD card in UHS-I SDR104 mode, PCIe link, both network controllers
  (`end0` with a Motorcomm YT8531 PHY, `enp1s0` RTL8111H), EHCI/OHCI,
  cpufreq, the lima GPU driver.
- The first boot service grew the root filesystem to the card size and
  generated the SSH host keys. Login on the serial console with the forced
  password change works.

Problem found:

- With the plain command line the kernel stops after the last initcall
  (`evm: HMAC attrs`), before "Run /init". With
  `clk_ignore_unused pd_ignore_unused` it boots. Both parameters were set
  together; which one is needed has not been isolated. Related message in
  both cases:
  `rockchip-pm-domain ...power-controller: failed to get clk at index 0: -517`
  followed by a `WARNING` in `__clk_put`. The parameters are now part of
  the default `EXTRA_CMDLINE`.

Harmless messages:

- `mmc0: Failed to initialize a non-removable card`: the board has no eMMC.
- `failed to load regulatory.db`: no wireless hardware.
- U-Boot `Card did not respond to voltage select`: probing the absent eMMC.

Second session, same day, with the parameters set in
`/etc/default/u-boot` and `extlinux.conf` regenerated by `u-boot-update`:

- The board boots unattended with the regenerated `extlinux.conf`.
- Both Ethernet ports get a link at 1 Gbit/s and an address by DHCP (IPv4
  and IPv6), one after the other with the same cable.
- A USB flash drive on the host port is detected as `sda`.
- `apt update && apt full-upgrade` works over the network; no updates were
  pending, so no kernel was replaced.
- Two consecutive reboots come back to the login prompt.

Harmless: `watchdog: watchdog0: watchdog did not stop!` at shutdown.

Kernel hook test on the board:
`apt install --reinstall linux-image-7.3.4+deb13-arm64` ran the
`initramfs-tools` and `zz-u-boot-menu` hooks. The initramfs was rebuilt,
`extlinux.conf` was rewritten with the same `append` line including
`clk_ignore_unused pd_ignore_unused`, and the board rebooted to the login
prompt with the new initramfs.

Release image v1.0.0 (root as the only account, built by CI): boots, the
first boot service runs, and the login as `root` on the serial console
forces a password change. `apt update` right after the first boot failed
with "not live" signature errors because the clock started in the past;
the board has no RTC, so apt only works after NTP has set the time.

Not yet tested: `apt full-upgrade` installing a new kernel version, LEDs
and buttons, USB device mode, eMMC.
