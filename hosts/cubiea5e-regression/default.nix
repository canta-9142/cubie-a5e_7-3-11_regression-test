{
  config,
  lib,
  modulesPath,
  variant,
  ...
}:
let
  inherit (config.boot.kernelPackages) kernel;
in
{
  imports = [
    (modulesPath + "/profiles/minimal.nix")
    (modulesPath + "/installer/sd-card/sd-image.nix")
  ];

  boot = {
    loader = {
      grub.enable = false;
      generic-extlinux-compatible.enable = true;
      timeout = 3;
    };
    initrd = {
      includeDefaultModules = false;
      availableKernelModules.ext2 = lib.mkForce false;
      systemd.tpm2.enable = false;
    };
    kernelParams = [ "cubie_regression=${variant}" ];
    kernelPatches = lib.mkForce [ ];
    extraModulePackages = lib.mkForce [ ];
  };

  hardware = {
    enableAllHardware = lib.mkForce false;
    deviceTree = {
      enable = true;
      name = "allwinner/sun55i-a527-cubie-a5e.dtb";
      filter = "sun55i-a527-cubie-a5e.dtb";
      overlays = lib.mkForce [ ];
    };
  };

  sdImage = {
    rootVolumeLabel = "CUBIE_TEST";
    firmwarePartitionName = "CUBIE_FW";
    populateFirmwareCommands = "";
    populateRootCommands = ''
      mkdir -p ./files/boot
      ${config.boot.loader.generic-extlinux-compatible.populateCmd} \
        -c ${config.system.build.toplevel} -d ./files/boot
    '';
  };

  networking = {
    hostName = "cubiea5e-regression";
    useDHCP = false;
    useNetworkd = true;
    nftables.enable = true;
    firewall.allowedUDPPorts = [ 68 ];
  };
  systemd = {
    tpm2.enable = false;
    network = {
      networks."10-wired" = {
        matchConfig.Type = "ether";
        networkConfig.DHCP = "ipv4";
      };
      wait-online.enable = false;
    };
  };

  services = {
    openssh = {
      enable = true;
      settings = {
        AllowUsers = [ "jinji" ];
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
      };
    };
    journald.settings.Journal = {
      Storage = "persistent";
      SyncIntervalSec = "10s";
      SystemMaxUse = "128M";
    };
  };
  users.mutableUsers = false;
  users.users.jinji = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keyFiles = [ ./jinji.pub ];
  };
  security.sudo.wheelNeedsPassword = false;

  environment.etc."cubie-regression.json".text = builtins.toJSON {
    inherit variant;
    inherit (kernel) version;
    source = {
      url = kernel.src.url;
      sha256 = kernel.hash;
    };
    patches = map (entry: entry.name) kernel.kernelPatches;
    dtb = config.hardware.deviceTree.name;
  };
  assertions = [
    {
      assertion = map toString kernel.patches == map (entry: toString entry.patch) kernel.kernelPatches;
      message = "The kernel build has patches outside the regression allowlist.";
    }
  ];

  system.stateVersion = "26.11";
}
