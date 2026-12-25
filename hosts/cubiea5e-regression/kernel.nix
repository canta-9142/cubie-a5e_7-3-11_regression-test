{ pkgs }:
let
  inherit (pkgs) lib stdenv buildPackages;
  makeFlags = import (pkgs.path + "/pkgs/os-specific/linux/kernel/common-flags.nix") {
    inherit lib stdenv buildPackages;
  };
  # arm64 defconfig is shared. Make the board's boot and observation drivers
  # built-in so they can probe before the root filesystem is mounted.
  builtIn = [
    "MODULES"
    "BINFMT_ELF"
    "BLK_DEV_INITRD"
    "RD_ZSTD"
    "DEVTMPFS"
    "EXT4_FS"
    "MMC"
    "MMC_BLOCK"
    "MMC_SUNXI"
    "I2C_MV64XXX"
    "MFD_AXP20X_I2C"
    "REGULATOR_AXP20X"
    "SUN55I_A523_CCU"
    "SUN55I_A523_R_CCU"
    "PINCTRL_SUN55I_A523"
    "PINCTRL_SUN55I_A523_R"
    "STMMAC_ETH"
    "STMMAC_PLATFORM"
    "DWMAC_SUN8I"
    "DWMAC_SUN55I"
    "NF_CONNTRACK"
    "NF_TABLES"
    "NF_TABLES_INET"
    "NFT_CT"
    "NFT_FIB_IPV4"
    "NFT_FIB_IPV6"
    "NFT_FIB_INET"
    "LEDS_GPIO"
    "LEDS_TRIGGER_HEARTBEAT"
    "FW_LOADER"
    "IKCONFIG"
    "IKCONFIG_PROC"
    "DEBUG_INFO_NONE"
  ];
  disabled = [
    "DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT"
    "LOCALVERSION_AUTO"
    "PCI"
    "WLAN"
    "RUST"
  ];
  cleanScriptShebangs = ''
    patchShebangs scripts
    for file in $(find arch -name install.sh); do
      patchShebangs "$file"
    done
  '';

  mkRelease =
    version: hash:
    let
      src = pkgs.fetchurl {
        url = "https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-${version}.tar.xz";
        inherit hash;
      };
      configfile = stdenv.mkDerivation {
        name = "linux-${version}-cubiea5e.config";
        inherit src makeFlags;
        strictDeps = true;
        __structuredAttrs = true;
        depsBuildBuild = [ buildPackages.stdenv.cc ];
        nativeBuildInputs = with buildPackages; [
          bison
          flex
        ];
        postPatch = "patchShebangs scripts";
        dontConfigure = true;
        buildPhase = ''
          runHook preBuild
          make "''${makeFlags[@]}" defconfig
          scripts/config --set-str LOCALVERSION "" \
            ${lib.concatMapStringsSep " " (symbol: "--enable ${symbol}") builtIn} \
            ${lib.concatMapStringsSep " " (symbol: "--disable ${symbol}") disabled}
          make "''${makeFlags[@]}" olddefconfig
          for symbol in ${lib.escapeShellArgs builtIn}; do
            if ! grep -qx "CONFIG_$symbol=y" .config; then
              echo "Expected CONFIG_$symbol=y" >&2
              exit 1
            fi
          done
          for symbol in ${lib.escapeShellArgs disabled}; do
            if grep -E "^CONFIG_$symbol=[ym]" .config; then
              exit 1
            fi
          done
          runHook postBuild
        '';
        installPhase = ''cp .config "$out"'';
      };
    in
    kernelPatches:
    (pkgs.linuxManualConfig {
      inherit
        version
        src
        configfile
        kernelPatches
        ;
      config = {
        CONFIG_MODULES = "y";
        CONFIG_FW_LOADER = "y";
      };
    }).overrideAttrs
      (old: {
        # build.nix adds a randstruct patch independently of kernelPatches.
        # Keep the patch phase an exact allowlist, including after kernel.override.
        patches = map (entry: entry.patch) old.passthru.kernelPatches;
        postPatch = cleanScriptShebangs;
        passthru = old.passthru // {
          inherit hash;
        };
      });

  linux7310 = mkRelease "7.3.10" "sha256-QtDpenVz83e5jzcraaccTnVRyWlJN5FxNPB21JYQMKE=";
  linux7311 = mkRelease "7.3.11" "sha256-gROyLUDzuXEoPhNOXGZrOtfzh02cHpu8A1bKP/bPxl4=";
in
{
  vanilla-7_3_10 = linux7310 [ ];
  vanilla-7_3_11 = linux7311 [ ];
  revert-7_3_11 = linux7311 [
    {
      name = "revert-e7876aaca263bc59982821b2c60f5239976888e5";
      patch = ./revert-e7876aa.patch;
    }
  ];
}
