# Cubie A5E Linux 7.3.y regression results

On a Radxa Cubie A5E, vanilla Linux 7.3.10 reached SSH from a USB root
filesystem. Vanilla 7.3.11 left no persistent boot record across two attempts.
Reverting `e7876aaca263bc59982821b2c60f5239976888e5` alone restored USB-root
boot and SSH on 7.3.11. [Stable DTS commit](https://github.com/gregkh/linux/commit/e7876aaca263bc59982821b2c60f5239976888e5)

## Hardware results

The comparison used the same Cubie A5E, BUFFALO USB flash drive, and NixOS
aarch64 userland, with the NVMe drive disconnected. Linux detected 2 GiB of RAM
on both successful runs. The board used its existing bootloader. Its revision
was unrecorded. [Test conditions and offline inspection](evidence/public/README.md)

| Kernel | Observed result | Main PIO IRQs | Taint |
| --- | --- | --- | --- |
| Vanilla 7.3.10 | USB root mounted, Ethernet linked, SSH succeeded | 11 entries, first `0 67 4` in the live device tree | `0` |
| Vanilla 7.3.11 | Green heartbeat on the first attempt. No heartbeat observed on the second. No persistent boot record on USB | 10 entries, first `0 69 4` in the DTB on USB | Unavailable |
| 7.3.11 with only the revert | USB root mounted, Ethernet linked, SSH succeeded | 11 entries, first `0 67 4` in the live device tree | `0` |

After both vanilla 7.3.11 attempts, the entire USB root partition matched the
original image byte for byte. The ext4 mount count was zero and there was no
persistent journal directory. The first attempt reached the kernel LED
heartbeat trigger. The stage at which each attempt stopped remains unknown.

The internal microSD boot attempt with vanilla 7.3.10 was separate from this
USB comparison. Applying the upstream pinctrl IRQ-bank fix has yet to be
tested on this board. [Upstream pinctrl fix](https://linux.googlesource.com/linux/kernel/git/torvalds/linux/+/c91d61f68440579b3cf7d802e939217c336ac938)

## Build evidence

The vanilla builds used the official kernel tarballs and empty source patch
lists. The revert build used the same 7.3.11 configuration and patched only
`arch/arm64/boot/dts/allwinner/sun55i-a523.dtsi`. The 7.3.10 and 7.3.11
configurations differed only in the release comment.

- [Vanilla 7.3.10 hardware log](evidence/public/vanilla-7_3_10-usb.log)
- [7.3.11 revert hardware log](evidence/public/revert-7_3_11-usb.log)
- [Build derivation audit](evidence/public/build-audit.json) and
  [patch-phase excerpts](evidence/public/kernel-patch-phases.log)
- [7.3.10 kernel configuration](evidence/public/linux-7.3.10.config) and
  [7.3.11 kernel configuration](evidence/public/linux-7.3.11.config)
- [Image SHA-256 hashes](evidence/public/image-sha256.txt)
- [Build and reproduction instructions](README.md)
