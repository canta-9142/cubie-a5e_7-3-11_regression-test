# Cubie A5E Linux 7.3.y リグレッション検証

Radxa Cubie A5E（Allwinner A527）をmicroSDから起動し、Linux stableの
[`e7876aaca263b`](https://github.com/gregkh/linux/commit/e7876aaca263bc59982821b2c60f5239976888e5)
が削除したPA GPIO IRQの影響を比較する。
上流の[pinctrlのIRQバンク番号修正](https://linux.googlesource.com/linux/kernel/git/torvalds/linux/+/c91d61f68440579b3cf7d802e939217c336ac938)と
[パッチのレビュー](https://patchwork.armbian.eu/project/patchwork/patch/20261210152926.355111-4-pmazzini@gmail.com/)が切り分けの根拠。

| イメージとNixOS構成の属性名 | Linux | ソースパッチ | PIO IRQの期待値 |
| --- | --- | --- | --- |
| `vanilla-7_3_10` | 7.3.10 | 0件 | 11組、先頭は `0 67 4` |
| `vanilla-7_3_11` | 7.3.11 | 0件 | 10組、先頭は `0 69 4` |
| `revert-7_3_11` | 7.3.11 | `revert-e7876aa.patch` だけ | 11組、先頭は `0 67 4` |

ソースは[kernel.orgのリリースtarball](https://cdn.kernel.org/pub/linux/kernel/v7.x/)を
SHA-256付きで固定している。カーネルはx86_64でクロスコンパイルし、ユーザーランドと
SDイメージの組み立てにはaarch64のパッケージセットを使う。全構成で共通の
arm64 defconfigと設定項目を使い、7.3.11の2構成は同一の生成済み `.config` を参照する。
ビルドツールの実行に必要なスクリプトのshebang調整はNixのビルド手順に含まれる。

## ビルドとパッチ監査

ノートPCから実行する。設定済みのNixデーモンがRyzenのリモートビルダーを利用する。
未コミットのファイルを含めて評価できるように `path:.` を使う。

```bash
images=(vanilla-7_3_10 vanilla-7_3_11 revert-7_3_11)
nix flake check path:. --no-build
nix build --dry-run 'path:.#vanilla-7_3_10'

for variant in "${images[@]}"; do
  nix build -L "path:.#$variant" --out-link "result-$variant" || break
done
```

成果物は `result-<属性名>/sd-image/cubiea5e-<属性名>.img.zst`。
下記はビルド前にも実行できる。NixOSが最終的に使うカーネルのderivationから、
パッチフェーズへ渡す実リストとソースを取得する。ビルド後にログも保存する。

```bash
mkdir -p evidence
for variant in "${images[@]}"; do
  kernel="path:.#nixosConfigurations.$variant.config.boot.kernelPackages.kernel"
  drv=$(nix eval --raw "$kernel.drvPath") || break
  nix derivation show "$drv" | jq 'to_entries[] | {
    derivation: .key,
    attributes: (.value.env.__json | fromjson | {src, patches, postPatch})
  }' > "evidence/$variant-derivation.json"
  nix log "$drv" > "evidence/$variant-build.log"       # カーネルのビルド後
done
```

期待値はvanilla両方の `.attributes.patches` が `[]`、revert版は
`revert-e7876aa.patch` のstore pathが1件。nixpkgsのカーネルパッケージが通常渡すパッチと、
共通ビルダーが別途追加するrandstructパッチを除外している。
ログ上の `patching file` はrevert版の `sun55i-a523.dtsi` にのみ現れる。

コンフィグ差分を確認する場合は、カーネル属性に `.configfile` を付けてビルドする。
Linuxのバージョンやコンパイラ情報などのコメントと、有効な設定差分を区別して記録する。

```bash
for variant in "${images[@]}"; do
  config="path:.#nixosConfigurations.$variant.config.boot.kernelPackages.kernel.configfile"
  nix build "$config" --out-link "result-$variant-config" || break
done
cmp result-vanilla-7_3_11-config result-revert-7_3_11-config
diff -u result-vanilla-7_3_10-config result-vanilla-7_3_11-config
```

## microSDへ書き込み

3構成とも同じU-Boot/SPLと同じ有線LANポート・ケーブルを使う。現在のSPI NOR上の
U-BootがSDのextlinuxを起動できるなら、そのU-Bootを3回とも使える。
SDにU-Bootを載せる場合は、ボードのDRAM容量に合うものを一度ビルドする。
この2つの属性は運用リポジトリで固定されているボード対応プロジェクトのU-Boot定義を再利用する。

```bash
nix build -L 'path:.#uboot-1gb' --out-link result-uboot        # 1 GBモデル
# 2 GB / 4 GBモデルでは上の代わりにこちらを実行
nix build -L 'path:.#uboot-2gb-4gb' --out-link result-uboot
sha256sum result-uboot/u-boot-sunxi-with-spl.bin
```

PCで `lsblk -p -o NAME,SIZE,MODEL,TRAN,MOUNTPOINTS` を実行して試験専用のmicroSDを特定し、
カード上のマウント済みパーティションをすべてアンマウントする。下記の `sd` はカード全体の
デバイス名に置き換える。`dd` でそのデバイスの既存データを上書きする。

```bash
variant=vanilla-7_3_10
sd=/dev/SD_CARD
set -o pipefail
zstd -dc "result-$variant/sd-image/cubiea5e-$variant.img.zst" \
  | sudo dd of="$sd" bs=4M conv=fsync status=progress
```

SD側のU-Bootを使う場合は、上の書き込みが成功してから次を実行する。最初のパーティションは
8 MiBから始まり、使用するボード定義のSPLの配置は先頭から128 KiB。
SPI NORから起動する場合はこの書き込みを省略する。
配置は[ボードのSDイメージ定義](https://github.com/patryk4815/nixos-cubie-a5e/blob/3e5e5951ef14b9f9686c9d17ffc63415e6df68b3/modules/disko.nix)に準拠する。

```bash
bootloader=result-uboot/u-boot-sunxi-with-spl.bin
test "$(stat -Lc %s "$bootloader")" -le "$(((8192 - 128) * 1024))" &&
  sudo dd if="$bootloader" of="$sd" bs=1024 seek=128 conv=notrunc,fsync
```

起動前にPCで第2パーティション（ラベル `CUBIE_TEST`）を読み取り専用でマウントし、
`boot/extlinux/extlinux.conf` の `LINUX`、`INITRD`、`FDT` と `APPEND` の
`cubie_regression=` を確認できる。FDTは同世代のカーネルがビルドした
`allwinner/sun55i-a527-cubie-a5e.dtb` を指す。次の例ではマウント先を `/mnt/cubie-test` とする。

```bash
boot=/mnt/cubie-test/boot
fdt=$(awk '$1 == "FDT" {print $2; exit}' "$boot/extlinux/extlinux.conf")
test -n "$fdt" &&
  nix develop path:. -c fdtget -t u "$boot/extlinux/$fdt" /soc/pinctrl@2000000 interrupts
```

取り外せる場合は検証中のNVMeを外し、誤って運用システムを起動する可能性を減らす。
3構成の切り替えは電源を落として書き込み済みカードを差し替えるか、その都度同じカードに
対象イメージを書き戻す。再書き込み前にログをPCに回収する。初回起動でルートFSが拡張される。
各イメージは初回起動でSSHホスト鍵を生成するので、同じIPでもPC側のknown_hostsを構成別に分ける。
CubieのSPI NORへ書き込む手順は含めていない。

## 実機で確認する項目

最初に `vanilla-7_3_10` で比較の基準を取る。各回で同じ有線ポートに接続して電源を入れ、
同じ時間（例として3分）待つ。ルーターのDHCPリースで `cubiea5e-regression` の
IPを確認し、`jinji@inspiron-5425` 用の鍵でログインする。ログ回収と電源断に使うため、
検証ホストの `jinji` はパスワードなしで `sudo` を実行できる。
緑色のオンボード電源LEDのHeartbeat、LANリンク、DHCP、SSHを個別に記録する。

```bash
# PC側。variant と ip は今回の試験に合わせる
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

7.3.11同士は `uname -r` が同じなので、`/proc/cmdline` と実際に渡ったDTの
IRQで識別する。taintは数値のまま保存し、0以外は
[Linuxのtaintビット定義](https://docs.kernel.org/admin-guide/tainted-kernels.html)と該当ログを照合する。
記録後はSSHから `sudo systemctl poweroff` を実行する。電源が物理的に切れない場合は
シャットダウンの完了を待ってから給電を止める。

### SSHに接続できない場合とオフラインのjournal回収

SSHに接続できなくても、Heartbeatが続けば少なくともLEDトリガーが動作する段階に達している。
Heartbeatが見えない場合は、LEDの初期化前、SDやU-Bootでの停止、カーネル停止などが候補に残る。
LANリンクやDHCPの結果と合わせて記録し、microSDをPCで読み出す。

```bash
# PC側。rootpart はmicroSDの第2パーティションに置き換える
rootpart=/dev/SD_ROOT_PARTITION
sudo mkdir -p /mnt/cubie-test
sudo mount -o ro,noload "$rootpart" /mnt/cubie-test
sudo find /mnt/cubie-test/var/log/journal -name '*.journal*' -printf '%h\n' | sort -u

# 表示されたディレクトリと --list-boots で確認したboot IDを使う
dir=/mnt/cubie-test/var/log/journal/MACHINE_ID
sudo journalctl --directory="$dir" --list-boots
boot_id=BOOT_ID
sudo journalctl --directory="$dir" --boot="$boot_id" -k --no-pager -o short-monotonic \
  > "evidence/$variant-sd-kernel.txt"
sudo journalctl --directory="$dir" --boot="$boot_id" --no-pager -o short-monotonic \
  > "evidence/$variant-sd-journal.txt"
sudo umount /mnt/cubie-test
```

`ro,noload` はカードを変更せずに読むための指定で、突然の電源断で未反映のext4トランザクションは
読み取れない。rootがマウントされる前や初回flush前に止まった場合も、永続journalには残らない。
起動の証拠が得られない場合は、まず7.3.10と同じ起動経路・SD・FDT・給電かを確認する。
`mmc0` のカード検出GPIOも対象のPIOを使うため、7.3.11でrootが見えない場合は
MMCのプローブとGPIO IRQを候補にして、Heartbeatと保存できたログで到達点を絞る。
通常の観測で不足するときは、同じ3構成に対して別のUSB 2.0ルートを使う対照試験で
microSDルートへの依存を切り分けられる。有線ドライバがリンクを確立する段階まで
到達すると確認できた場合は、netconsoleを追加の試験として検討する。

### 記録表

| 構成 | SDルート / boot ID | Heartbeat | LANリンク / DHCP | SSH | taint / IRQとログの所見 |
| --- | --- | --- | --- | --- | --- |
| `vanilla-7_3_10` | 未測定 | | | | |
| `vanilla-7_3_11` | 未測定 | | | | |
| `revert-7_3_11` | 未測定 | | | | |

報告にはカード・ボードのDRAM容量・U-Bootの由来とハッシュ、derivationのパッチ一覧、
DTのIRQ列、各実機で採取した証拠を添える。パッチ済み運用構成の結果は比較の背景として扱う。
