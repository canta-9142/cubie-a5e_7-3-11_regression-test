# Cubie A5E Linux 7.3.y regression evidence

Vanilla Linux 7.3.10 and 7.3.11 with only the PA GPIO interrupt removal reverted
mounted the USB root filesystem and accepted SSH connections on the same
Radxa Cubie A5E. Vanilla 7.3.11 showed a green heartbeat on one attempt, but
its USB root partition had no persistent changes after two attempts.

## Test conditions and results

The successful runs identify the board as a Radxa Cubie A5E with 2 GiB of RAM
visible to Linux. The comparison used the board's existing bootloader, a BUFFALO
USB flash drive, and a NixOS aarch64 userland. The NVMe drive was disconnected.
The bootloader revision was unrecorded. Both successful runs enumerate the
flash drive on EHCI controller `4200000.usb`, mount `/dev/sda2` as ext4, and
bring up Ethernet on `end1`. The boot instructions are in the
[project README](../../README.md).

| Kernel | Hardware outcome | PIO IRQ entries | Kernel taint |
| --- | --- | --- | --- |
| Vanilla 7.3.10 | USB root mounted, Ethernet linked, SSH succeeded | 11, first `0 67 4` in the live DT | `0` |
| Vanilla 7.3.11 | Green heartbeat on the first attempt, no observed heartbeat on the second. No persistent boot record on USB | 10, first `0 69 4` in the DTB on USB | Unavailable |
| 7.3.11 with only the revert | USB root mounted, Ethernet linked, SSH succeeded | 11, first `0 67 4` in the live DT | `0` |

The red LED was already lit before the first vanilla 7.3.11 heartbeat and
remained lit during the successful revert boot. Its function is unknown.

The microSD baseline is a separate observation. Vanilla 7.3.10 did not boot
from the internal microSD slot in trials with and without SD-resident U-Boot.
Linux detected the card when it was inserted after the operational NVMe system
had booted. The stable-release comparison therefore used USB root.

## Vanilla 7.3.11 offline inspection

After the two attempts, partition 2 of the USB flash drive was inspected with
`debugfs`, `dumpe2fs`, and a read-only `ro,noload` mount.

- extlinux identified the image as `vanilla-7_3_11` and selected its
  `allwinner/sun55i-a527-cubie-a5e.dtb`.
- The main PIO `interrupts` property had the following GIC triplets. The
  live property could not be collected for this variant.

  ```text
  0 69 4  0 71 4  0 73 4  0 75 4  0 77 4
  0 79 4  0 81 4  0 83 4  0 85 4  0 140 4
  ```

- The ext4 superblock reported a clean filesystem, a mount count of zero,
  and no last mount time. The root partition had no `/var/log/journal`
  directory.
- The complete root partition matched the corresponding byte range of the
  original image. This was recorded by the following comparison, where the
  partition started at LBA 77824 and the sector size was 512 bytes.

  ```bash
  zstd -dc result-vanilla-7_3_11/sd-image/cubiea5e-vanilla-7_3_11.img.zst \
    | tail -c "+$((77824 * 512 + 1))" | sudo cmp - /dev/sda2
  ```

The first attempt reached the kernel heartbeat trigger. The USB inspection
shows that neither attempt left a persistent root-filesystem change. The
failure point and the effect of applying the upstream pinctrl fix on this
board remain unverified. [Upstream pinctrl fix](https://linux.googlesource.com/linux/kernel/git/torvalds/linux/+/c91d61f68440579b3cf7d802e939217c336ac938)

## Published files

- [Vanilla 7.3.10 hardware log](vanilla-7_3_10-usb.log) and
  [7.3.11 revert hardware log](revert-7_3_11-usb.log). Both captures include
  the kernel release, command line, root filesystem, live PIO IRQ list,
  taint value, interrupt counters, and kernel journal. Ethernet MAC addresses
  are redacted.
- [Build derivation audit](build-audit.json) and
  [kernel patch-phase excerpts](kernel-patch-phases.log). The vanilla kernels
  used empty source patch lists. The revert changed only
  `arch/arm64/boot/dts/allwinner/sun55i-a523.dtsi`.
- [7.3.10 kernel configuration](linux-7.3.10.config) and
  [7.3.11 kernel configuration](linux-7.3.11.config). Only the release
  comment differs. Both 7.3.11 derivations reference the latter file.
- [SHA-256 hashes of the three compressed images](image-sha256.txt) and
  [the exact revert patch](../../hosts/cubiea5e-regression/revert-e7876aa.patch).
