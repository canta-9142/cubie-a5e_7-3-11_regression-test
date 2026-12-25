{
  description = "Vanilla Linux 7.3.y regression tests on the Radxa Cubie A5E";

  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.zst";
    # Only used for the optional SD bootloader, with its original nixpkgs pin.
    cubiea5e = {
      url = "github:patryk4815/nixos-cubie-a5e";
      flake = false;
    };
    nixpkgs-uboot.url = "github:NixOS/nixpkgs/nixos-26.05";
  };

  outputs =
    {
      nixpkgs,
      cubiea5e,
      nixpkgs-uboot,
      ...
    }:
    let
      inherit (nixpkgs) lib;
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      kernelPkgs = import nixpkgs {
        localSystem = "x86_64-linux";
        crossSystem = "aarch64-linux";
      };
      kernels = import ./hosts/cubiea5e-regression/kernel.nix { pkgs = kernelPkgs; };
      configs = lib.mapAttrs (
        variant: kernel:
        lib.nixosSystem {
          modules = [
            ./hosts/cubiea5e-regression
            {
              nixpkgs.hostPlatform = "aarch64-linux";
              boot.kernelPackages = kernelPkgs.linuxPackagesFor kernel;
              image.baseName = "cubiea5e-${variant}";
            }
          ];
          specialArgs = { inherit variant; };
        }
      ) kernels;
      uboot = import (cubiea5e + "/modules/uboot.nix") {
        pkgs = nixpkgs-uboot.legacyPackages.aarch64-linux;
      };
    in
    {
      nixosConfigurations = configs;
      packages.x86_64-linux = lib.mapAttrs (_: host: host.config.system.build.sdImage) configs // {
        uboot-1gb = uboot.mainline-1gb;
        uboot-2gb-4gb = uboot.mainline-2gb;
      };
      devShells.x86_64-linux.default = pkgs.mkShellNoCC {
        packages = with pkgs; [
          deadnix
          dtc
          statix
        ];
      };
      formatter.x86_64-linux = pkgs.nixfmt-tree;
    };
}
