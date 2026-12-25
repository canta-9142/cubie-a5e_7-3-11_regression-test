# Cubie A5E Linux 7.3.y regression test

This NixOS flake tests the Radxa Cubie A5E (Allwinner A527) with two vanilla
stable releases and a build that reverts the PA GPIO interrupt removal. The
stable commit, upstream pinctrl change, and review discussion describe the
change under investigation. [Stable DTS commit](https://github.com/gregkh/linux/commit/e7876aaca263bc59982821b2c60f5239976888e5) ·
[Upstream IRQ-bank fix](https://linux.googlesource.com/linux/kernel/git/torvalds/linux/+/c91d61f68440579b3cf7d802e939217c336ac938) ·
[Patch review](https://patchwork.armbian.eu/project/patchwork/patch/20261210152926.355111-4-pmazzini@gmail.com/)

On the same board and USB flash drive, vanilla 7.3.10 and 7.3.11 with the revert
mounted the root filesystem and accepted SSH connections. Vanilla 7.3.11 showed
a green heartbeat on one attempt and no heartbeat on another. Its USB root
partition still matched the image byte for byte after both attempts. The
[hardware results and build evidence](evidence/public/README.md) include the
boot logs, kernel configurations, patch audit, and offline findings.

| Flake attribute | Linux version | Source patches | PIO IRQs in the DTB |
| --- | --- | --- | --- |
| `vanilla-7_3_10` | 7.3.10 | None | 11 entries, starting with `0 67 4` |
| `vanilla-7_3_11` | 7.3.11 | None | 10 entries, starting with `0 69 4` |
| `revert-7_3_11` | 7.3.11 | `revert-e7876aa.patch` | 11 entries, starting with `0 67 4` |

The flake pins the official tarballs by SHA-256. It cross-compiles the kernel
on x86_64 and uses aarch64 packages for user space and image assembly. All
variants use the same arm64 defconfig and settings. Both 7.3.11 variants share
the generated `.config`. The Nix build adjusts script interpreter paths for
the build environment. [Kernel.org release archives](https://cdn.kernel.org/pub/linux/kernel/v7.x/)

## Build and audit the kernels

Use Bash and run these commands from the repository root on an x86_64 Nix
host with access to an aarch64 builder for image assembly. An existing Nix
remote builder can handle both architectures. If you are reproducing the test
on your own board, put your SSH public key in
[`hosts/cubiea5e-regression/jinji.pub`](hosts/cubiea5e-regression/jinji.pub)
before building.

```bash
images=(vanilla-7_3_10 vanilla-7_3_11 revert-7_3_11)
nix flake check path:. --no-build
nix build --dry-run 'path:.#vanilla-7_3_10'

for variant in "${images[@]}"; do
  nix build -L "path:.#$variant" --out-link "result-$variant" || break
done
```

Each image is at `result-<variant>/sd-image/cubiea5e-<variant>.img.zst`.
The following commands record the source and patch list from the actual
kernel build derivation and save the build log after the build.

```bash
mkdir -p evidence
for variant in "${images[@]}"; do
  kernel="path:.#nixosConfigurations.$variant.config.boot.kernelPackages.kernel"
  drv=$(nix eval --raw "$kernel.drvPath") || break
  nix derivation show "$drv" | jq 'to_entries[] | {
    derivation: .key,
    attributes: (.value.env.__json | fromjson | {src, patches, postPatch})
  }' > "evidence/$variant-derivation.json"
  nix log "$drv" > "evidence/$variant-build.log"
done
```

The vanilla derivations have an empty patch list. The revert derivation lists
only `revert-e7876aa.patch`. The kernel definition excludes the default
nixpkgs kernel patches and the randstruct patch added by its common kernel
builder. The revert build log records one patched file, `sun55i-a523.dtsi`.

```bash
for variant in "${images[@]}"; do
  config="path:.#nixosConfigurations.$variant.config.boot.kernelPackages.kernel.configfile"
  nix build "$config" --out-link "result-$variant-config" || break
done
cmp result-vanilla-7_3_11-config result-revert-7_3_11-config
diff -u result-vanilla-7_3_10-config result-vanilla-7_3_11-config
```

The archived 7.3.10 and 7.3.11 configurations differ only in the comment
identifying the kernel release.

## Write and boot an image

Identify the test drive with `lsblk -p -o NAME,SIZE,MODEL,TRAN,MOUNTPOINTS`
and unmount all of its mounted partitions. Set `drive` to the device for the
entire drive. **Writing the image overwrites the selected drive.**

```bash
variant=vanilla-7_3_10
drive=/dev/TEST_DRIVE
set -o pipefail
zstd -dc "result-$variant/sd-image/cubiea5e-$variant.img.zst" \
  | sudo dd of="$drive" bs=4M conv=fsync status=progress
```

### USB flash drive

Use a board bootloader with USB mass-storage and extlinux support. Write the
image once as shown above. With power disconnected, leave the microSD slot
empty, remove the NVMe drive, and insert the USB flash drive into the Type-A
port. The kernel has the USB storage drivers built in and finds the root
filesystem by its `CUBIE_TEST` label. This is the boot path used for the
published comparison.

### microSD

A compatible bootloader already installed in SPI NOR can load extlinux from
the card. For a card with its own SPL and U-Boot, build the package that matches
the board's DRAM size. These packages reuse the pinned board support project's
U-Boot definitions.

```bash
uboot=uboot-2gb-4gb  # Use uboot-1gb for the 1 GB model.
nix build -L "path:.#$uboot" --out-link result-uboot
sha256sum result-uboot/u-boot-sunxi-with-spl.bin
```

When using SD-resident U-Boot, run the following after the image write
succeeds. The first partition starts at 8 MiB, and this board definition
places the SPL at 128 KiB. [Board image layout](https://github.com/patryk4815/nixos-cubie-a5e/blob/3e5e5951ef14b9f9686c9d17ffc63415e6df68b3/modules/disko.nix)

```bash
bootloader=result-uboot/u-boot-sunxi-with-spl.bin
test "$(stat -Lc %s "$bootloader")" -le "$(((8192 - 128) * 1024))" &&
  sudo dd if="$bootloader" of="$drive" bs=1024 seek=128 conv=notrunc,fsync
```

### Inspect the boot files and switch variants

Mount partition 2 (`CUBIE_TEST`) read-only. Check `LINUX`, `INITRD`, `FDT`,
and the `cubie_regression=` argument in `boot/extlinux/extlinux.conf`.
The `FDT` entry selects the DTB built by the kernel in that image. With the
partition mounted at `/mnt/cubie-test`, read the GPIO IRQ definition as follows.

```bash
boot=/mnt/cubie-test/boot
fdt=$(awk '$1 == "FDT" {print $2; exit}' "$boot/extlinux/extlinux.conf")
test -n "$fdt" &&
  nix develop path:. -c fdtget -t u "$boot/extlinux/$fdt" /soc/pinctrl@2000000 interrupts
```

Use the same bootloader, storage device, wired port, and cable throughout the
comparison. Disconnect power before swapping drives. Save the logs before
reusing a drive, and reapply the SPL if you overwrite a card that uses
SD-resident U-Boot. The root filesystem grows on first boot. Each fresh image
generates an SSH host key, so keep a separate known-hosts file per variant.

## Collect hardware evidence

Start with `vanilla-7_3_10`. Wait the same amount of time for each attempt,
such as three minutes. Record the green LED heartbeat, Ethernet link, DHCP
lease, and SSH result separately. Look for `cubiea5e-regression` in the DHCP
leases and log in as `jinji` with the configured key. The test user has
passwordless `sudo` for log collection and shutdown.

```bash
# Set variant and ip for this attempt on the workstation.
mkdir -p evidence
ssh -o "UserKnownHostsFile=$PWD/evidence/$variant-known_hosts" "jinji@$ip" '
  uname -r
  cat /proc/cmdline /etc/cubie-regression.json
  zcat /proc/config.gz | sha256sum
  findmnt -no SOURCE,FSTYPE /
  lsblk -o NAME,TYPE,FSTYPE,LABEL,MOUNTPOINTS
  tr "\000" "\n" < /sys/firmware/devicetree/base/compatible
  od -An -v -tu4 --endian=big /sys/firmware/devicetree/base/soc/pinctrl@2000000/interrupts
  cat /proc/sys/kernel/tainted /proc/modules
  for led in /sys/class/leds/*/trigger; do
    [ ! -r "$led" ] || { printf "%s " "$led"; cat "$led"; }
  done
  ip -br address
  cat /proc/interrupts
  sleep 5
  cat /proc/interrupts
  sudo journalctl --sync
  sudo journalctl -b -k --no-pager -o short-monotonic
  sudo journalctl -b --no-pager -o short-monotonic
' > "evidence/$variant-live.txt"
```

Use `/proc/cmdline` and the live IRQ list to distinguish the two 7.3.11
variants. Record the taint value and interpret any set bits against the kernel
logs. Shut down with `sudo systemctl poweroff` after collecting the evidence.
If the board stays powered, allow shutdown to finish before disconnecting
supply power. [Linux taint flags](https://docs.kernel.org/admin-guide/tainted-kernels.html)

### Read the journal offline

If SSH is unavailable, record the LED, link, and DHCP observations before
moving the drive to the workstation. A green heartbeat establishes that the
LED trigger ran. Journal entries are available only once persistent logging
has written to the root filesystem.

```bash
# Set rootpart to the second partition of the test drive.
rootpart=/dev/TEST_ROOT_PARTITION
sudo mkdir -p /mnt/cubie-test
sudo mount -o ro,noload "$rootpart" /mnt/cubie-test
sudo find /mnt/cubie-test/var/log/journal -name '*.journal*' -printf '%h\n' | sort -u

# Use the directory shown above and the boot ID from --list-boots.
dir=/mnt/cubie-test/var/log/journal/MACHINE_ID
sudo journalctl --directory="$dir" --list-boots
boot_id=BOOT_ID
sudo journalctl --directory="$dir" --boot="$boot_id" -k --no-pager -o short-monotonic \
  > "evidence/$variant-offline-kernel.txt"
sudo journalctl --directory="$dir" --boot="$boot_id" --no-pager -o short-monotonic \
  > "evidence/$variant-offline-journal.txt"
sudo umount /mnt/cubie-test
```

The mount options prevent journal replay. After an abrupt power cut, pending
ext4 transactions may be absent from the readout. When reporting results,
include the boot medium, board RAM, bootloader if known, kernel patch list,
DT IRQ list, and observations for each attempt.

If the microSD baseline fails, verify the SPL, boot files, and power before
comparing releases. The SD card-detect GPIO uses the affected PIO controller.
Repeating the comparison with USB storage removes that dependency from the
root filesystem path. Consider kernel netconsole for a separate diagnostic
run if the Ethernet link works and the persistent journal is insufficient.

## License

The original Nix configuration and documentation are available under the
[MIT License](LICENSE). Copyright (c) 2026 Kanta Imai.

The [revert patch](hosts/cubiea5e-regression/revert-e7876aa.patch) includes
excerpts from the Linux kernel's `sun55i-a523.dtsi`, copyright (C) 2023-2024
Arm Ltd. The upstream file is dual-licensed under `GPL-2.0-only OR MIT`.
The included excerpts use the MIT option. [Upstream source and license notice](https://raw.githubusercontent.com/gregkh/linux/v7.3.11/arch/arm64/boot/dts/allwinner/sun55i-a523.dtsi)
