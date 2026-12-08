{
  nixpkgs,
  pkgs,
  system ? "x86_64-linux",
}: let
  nixos = nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [./configuration.nix];
  };

  toplevel = nixos.config.system.build.toplevel;
  kernel = "${nixos.config.system.build.kernel}/bzImage";
  initrd = "${nixos.config.system.build.initialRamdisk}/initrd";

  rootfsImg = pkgs.callPackage "${nixpkgs}/nixos/lib/make-ext4-fs.nix" {
    storePaths = [toplevel];
    volumeLabel = "modus-root";
    # Provide /init and /sbin/init symlinks so direct kernel boot works even
    # when the caller omits init=... on the kernel command line.
    populateImageCommands = ''
      mkdir -p ./files/etc ./files/sbin ./files/run ./files/proc ./files/sys ./files/dev ./files/tmp ./files/var
      touch ./files/etc/NIXOS
      ln -s ${toplevel}/init ./files/init
      ln -s ${toplevel}/init ./files/sbin/init
    '';
  };

  cmdline = nixpkgs.lib.concatStringsSep " " (
    nixos.config.boot.kernelParams
    ++ [
      "root=LABEL=modus-root"
      "rw"
      "init=${toplevel}/init"
    ]
  );
in
  pkgs.runCommand "modus-linux-guest" {} ''
    mkdir -p $out
    ln -s ${kernel} $out/bzImage
    ln -s ${initrd} $out/initrd
    ln -s ${rootfsImg} $out/rootfs.img
    ln -s ${toplevel} $out/toplevel
    printf '%s\n' '${cmdline}' > $out/cmdline
  ''
