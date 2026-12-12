{
  config,
  lib,
  pkgs,
  ...
}: let
  # Announce the application before Cage selects a mode for the tile.
  kiosk = name: title: command:
    pkgs.writeShellScriptBin name ''
      echo "Starting ${title}" > /dev/hvc0
      export WLR_RENDERER=pixman
      exec ${lib.getExe pkgs.cage} -- ${command} "$@"
    '';
  modusFoot = kiosk "modus-foot" "Foot" "${lib.getExe pkgs.foot} -f 'DejaVu Sans Mono:size=12'";
  modusBrowser = pkgs.writeShellScriptBin "modus-browser" ''
    echo "Starting Chromium" > /dev/hvc0
    export WLR_RENDERER=pixman
    exec ${lib.getExe pkgs.cage} -s -- ${lib.getExe pkgs.chromium} \
      --ozone-platform=wayland \
      --no-sandbox \
      --no-first-run \
      --test-type \
      --disable-features=HighEfficiencyModeAvailable,MemorySaver \
      "$@"
  '';
in {
  system.stateVersion = "26.11";

  # Brand the guest OS identity as Modus Linux (NixOS-based).
  system.nixos = {
    distroId = "modus-linux";
    distroName = "Modus Linux";
    vendorName = "Modus";
    vendorId = "modus";
    extraOSReleaseArgs = {
      PRETTY_NAME = "Modus Linux (NixOS)";
      ANSI_COLOR = "38;2;76;120;153";
      HOME_URL = "https://modus.systems";
    };
  };

  # Direct kernel + initrd boot without a disk bootloader.
  boot = {
    kernelPackages = pkgs.linuxPackages_latest;
    loader.grub.enable = false;
    tmp.useTmpfs = true;

    kernelParams = [
      "console=hvc0"
      "loglevel=3"
      "quiet"
      "fbcon=map:9"
    ];

    initrd = {
      availableKernelModules = [
        "virtio_blk"
        "virtio_net"
        "virtio_gpu"
        "virtio_console"
        "virtio_mmio"
        "virtio_pci"
        "ext4"
        "squashfs"
        "overlay"
      ];
      kernelModules = [
        "virtio_blk"
        "virtio_pci"
        "virtio_mmio"
        "virtio_console"
        "ext4"
        "overlay"
      ];
    };

    kernelModules = [
      "virtio_net"
      "virtio_gpu"
      "virtio_input"
      "squashfs"
    ];
  };

  fileSystems."/" = {
    device = "/dev/disk/by-label/modus-root";
    fsType = "ext4";
    autoResize = true;
  };

  # Enable DRM/KMS graphics stack for virtio-gpu and Wayland compositors.
  hardware.graphics.enable = true;

  fonts.fontconfig.defaultFonts.monospace = ["DejaVu Sans Mono"];
  fonts.packages = with pkgs; [
    dejavu_fonts
  ];

  # Automatic passwordless login on virtio console hvc0.
  services.getty.autologinUser = "root";
  users.users.root.initialHashedPassword = "";

  # Predictable eth0 interface with DHCP via systemd-networkd.
  networking = {
    hostName = "modus-linux";
    useDHCP = false;
    useNetworkd = true;
    usePredictableInterfaceNames = false;
    firewall.enable = false;
  };

  systemd = {
    network = {
      enable = true;
      networks."10-eth0" = {
        # Match eth0 (with net.ifnames=0) and fallback predictable ethernet names.
        matchConfig.Type = "ether";
        networkConfig.DHCP = "yes";
      };
    };

    services = {
      # Disable tty1 getty so fbcon/getty never paints a TTY onto virtio-gpu before Chromium.
      "getty@tty1".enable = false;

      # Register the pre-populated /nix/store closure on first boot.
      register-nix-paths = {
        description = "Register Nix Store Paths";
        unitConfig = {
          DefaultDependencies = false;
          ConditionPathExists = "/nix-path-registration";
        };
        wantedBy = ["sysinit.target"];
        before = [
          "sysinit.target"
          "shutdown.target"
          "nix-daemon.socket"
          "nix-daemon.service"
        ];
        after = ["local-fs.target"];
        conflicts = ["shutdown.target"];
        restartIfChanged = false;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = ''
          ${lib.getExe' config.nix.package.out "nix-store"} --load-db < /nix-path-registration
          touch /etc/NIXOS
          ${lib.getExe' config.nix.package.out "nix-env"} -p /nix/var/nix/profiles/system --set /run/current-system
          rm -f /nix-path-registration
        '';
      };
    };
  };

  # Enable modern Nix CLI and flakes inside the guest.
  nix = {
    enable = true;
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
    };
  };

  environment = {
    etc = {
      # Write /etc/os-release explicitly so ID=modus-linux and ID_LIKE=nixos stay
      # unquoted for literal consumers alongside full NixOS metadata.
      "os-release".text = lib.mkForce ''
        ID=modus-linux
        ID_LIKE=nixos
        NAME="Modus Linux"
        PRETTY_NAME="Modus Linux (NixOS)"
        ANSI_COLOR="38;2;76;120;153"
        HOME_URL="https://modus.systems"
        VERSION="${config.system.nixos.release} (${config.system.nixos.codeName})"
        VERSION_CODENAME=${lib.toLower config.system.nixos.codeName}
        VERSION_ID=${config.system.nixos.release}
        BUILD_ID=${config.system.nixos.version}
        DEFAULT_HOSTNAME=modus-linux
      '';

      # Install Modus fastfetch branding in both /etc/fastfetch and /etc/xdg/fastfetch.
      "fastfetch/config.jsonc".source = ./fastfetch.jsonc;
      "fastfetch/modus-logo.txt".source = ./modus-logo.txt;
      "xdg/fastfetch/config.jsonc".source = ./fastfetch.jsonc;
    };

    systemPackages = with pkgs; [
      fastfetch
      chromium
      cage
      foot
      modusBrowser
      modusFoot
      git
      gcc
      gnumake
      curl
      iproute2
      htop
      vim
    ];
  };

  # Keep the guest image lean and fast to build.
  documentation.enable = false;
}
