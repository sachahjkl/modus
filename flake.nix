{
  description = "A fast, modular operating system, sandboxed by default";

  nixConfig = {
    extra-substituters = ["https://cache.froment.software"];
    extra-trusted-public-keys = ["homelab-cache-1:ZaUHSv8slKsAKc9kd0AGI8p1HUjUumfho7ShgUVlnUg="];
  };

  inputs = {
    nixpkgs.url = "https://flakehub.com/f/NixOS/nixpkgs/0.2605";
    git-hooks = {
      url = "https://flakehub.com/f/cachix/git-hooks.nix/0.1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs: let
    # The first machine is x86-64 under QEMU. The build host is the same.
    system = "x86_64-linux";
    pkgs = inputs.nixpkgs.legacyPackages.${system};
    lib = inputs.nixpkgs.lib;

    # Formula, the low-level compiler for modus modules, kernel, boot program,
    # and modustool, pinned at v0.4.2. Built from freestanding C11 (`bootstrap/formula.c`
    # + `bootstrap/system_linux.s`) with zero libc and zero Odin, alongside its
    # standard library (`share/formula/library`, including `formula:lexer` and `formula:parser`).
    formulaRelease = "0.4.2";
    formulaSrc = pkgs.fetchFromGitHub {
      owner = "sachahjkl";
      repo = "formula";
      rev = "32f2ac35418b35b3c122acac3d2d5a39a1cae2b5";
      hash = "sha256-iJMPC46w9FGoaFvXgph3B7o4Z4f11KBGWH5swVxRKaw=";
    };
    formula = pkgs.stdenvNoCC.mkDerivation {
      pname = "formula";
      version = formulaRelease;
      src = formulaSrc;
      nativeBuildInputs = [
        pkgs.llvmPackages_18.clang-unwrapped
        pkgs.binutils-unwrapped
      ];
      buildPhase = ''
        runHook preBuild
        clang -std=c11 -ffreestanding -fno-builtin -nostdinc -fno-stack-protector \
          -fno-pic -fno-pie -Wall -Wextra -Werror -O2 -Ibootstrap -c -o formula.o bootstrap/formula.c
        as -o system_linux.o bootstrap/system_linux.s
        ld -static -nostdlib -e _start -o formula formula.o system_linux.o
        runHook postBuild
      '';
      installPhase = ''
        runHook preInstall
        mkdir -p $out/bin $out/share/formula/library
        cp formula $out/bin/formula
        chmod 0755 $out/bin/formula
        cp -r library/. $out/share/formula/library/
        runHook postInstall
      '';
      doInstallCheck = true;
      installCheckPhase = ''
        runHook preInstallCheck
        unset FORMULA_ROOT
        test "$($out/bin/formula --version)" = "formula ${formulaRelease}"
        runHook postInstallCheck
      '';
      meta = {
        description = "A low-level, data-oriented programming language";
        homepage = "https://formula.modus.systems/";
        license = lib.licenses.mit;
        mainProgram = "formula";
        platforms = ["x86_64-linux"];
      };
    };

    # Pure-Formula Lex evaluator, formatter, and linter (`sachahjkl/lex`),
    # compiled with Formula (zero Odin, zero libc).
    lexRelease = "0.1.0";
    lexSrc = pkgs.fetchFromGitHub {
      owner = "sachahjkl";
      repo = "lex";
      rev = "4cbec79ff069aadf755571f62938ca8f79e311ed";
      hash = "sha256-ohQUuf+gO8ruTh2KFdZfF/whnA2WHgRWfDEK3AOS7dM=";
    };
    lex = pkgs.stdenvNoCC.mkDerivation {
      pname = "lex";
      version = lexRelease;
      src = lexSrc;
      nativeBuildInputs = [formula];
      buildPhase = ''
        runHook preBuild
        export HOME=$TMPDIR
        formula --release --collection lex=src --out build build build.fm
        runHook postBuild
      '';
      installPhase = ''
        runHook preInstall
        mkdir -p $out/bin
        cp build/lex $out/bin/lex
        chmod 0755 $out/bin/lex
        runHook postInstall
      '';
      doInstallCheck = true;
      installCheckPhase = ''
        runHook preInstallCheck
        test "$($out/bin/lex version)" = "lex ${lexRelease}"
        runHook postInstallCheck
      '';
      meta = {
        description = "A typed, lazy expression and declaration language";
        homepage = "https://lex.modus.systems/";
        license = lib.licenses.mit;
        mainProgram = "lex";
        platforms = ["x86_64-linux"];
      };
    };

    # QEMU with no io_uring: its main loop then waits on epoll. With io_uring,
    # QEMU 10.2 sometimes misses the wake-up of a finished request, so the
    # firmware waits 135 s for the answer of the software TPM and cancels it
    # (https://gitlab.com/qemu-project/qemu/-/work_items/4581;
    # docs/TRUSTED_BOOT.md, "The machines of the TPM"). One target: the
    # system emulates x86-64 only, and each other target only adds build time.
    qemu = pkgs.qemu.override {
      uringSupport = false;
      hostCpuTargets = ["x86_64-softmmu"];
    };

    # chibicc, the C compiler of the module c_compiler and the bootstrap chain:
    # its source at one commit with the patches and the files of the system, as
    # one folder of the store (src/md/infrastructure/outside_source.md).
    chibiccSource = pkgs.callPackage ./src/outside/chibicc/chibicc.nix {};
    chibiccHost = pkgs.callPackage ./src/outside/chibicc/chibicc_host.nix {};

    # Zero-Odin build tools for `tools/modustool`: pure-Formula `formula` and
    # `lex`, `chibicc` and plain `clang`/`as`/`ld` for `bootstrap-verify`,
    # `nasm`/`ld.lld`/`llvm-objdump` for kernel linking and 0-SIMD proof, and
    # QEMU/OVMF/TPM/crypto utilities.
    buildTools = [
      formula
      lex
      chibiccHost
      pkgs.llvmPackages_18.clang-unwrapped
      pkgs.binutils-unwrapped
      pkgs.llvmPackages.lld
      pkgs.llvmPackages.bintools-unwrapped
      pkgs.nasm
      qemu
      pkgs.coreutils
      pkgs.openssl
      pkgs.swtpm
      pkgs.sbsigntool
      pkgs.python3Packages.virt-firmware
      pkgs.zstd
    ];

    # Node 24 runs the host of the browser machine in the development shell.
    browserMachineHost = pkgs.nodejs-slim_24;

    # The pointer theme of the owner (docs/POINTERS.md): "Posy's Cursor",
    # scoped to the default development shell only.
    pointerTheme =
      (import inputs.nixpkgs {
        inherit system;
        config.allowUnfreePredicate = package: inputs.nixpkgs.lib.getName package == "posy-cursors";
      }).posy-cursors;

    # The firmware of the machines of the measure and of the machine of the
    # TPM with Secure Boot off.
    ovmfWithTpm = pkgs.OVMF.override {tpmSupport = true;};

    # The UEFI firmware of the first machine. modustool reads these names.
    firmware = {
      OVMF_CODE = "${pkgs.OVMF.fd}/FV/OVMF_CODE.fd";
      OVMF_VARS = "${pkgs.OVMF.fd}/FV/OVMF_VARS.fd";
      OVMF_TPM_CODE = "${ovmfWithTpm.fd}/FV/OVMF_CODE.fd";
      OVMF_TPM_VARS = "${ovmfWithTpm.fd}/FV/OVMF_VARS.fd";
      OVMF_FULL_CODE = "${pkgs.OVMFFull.fd}/FV/OVMF_CODE.fd";
      OVMF_FULL_VARS = "${pkgs.OVMFFull.fd}/FV/OVMF_VARS.fd";
      FONT_SOURCE = "${pkgs.spleen}/share/fonts/misc";
    };

    ownerPointerTheme = {
      POINTER_THEME_SOURCE = "${pointerTheme}/share/icons/Posy_Cursor/cursors";
    };

    paperMonoFile = name: hash:
      pkgs.fetchurl {
        url = "https://raw.githubusercontent.com/paper-design/paper-mono/74fc5537cc1f7b39aa8cccfa7dd3822e17143cca/fonts/ttf/${name}";
        inherit hash;
      };
    b612File = name: hash:
      pkgs.fetchurl {
        url = "https://raw.githubusercontent.com/polarsys/b612/48ac6ba67ecab8123e8e36d6aa05367db0c7b638/fonts/ttf/${name}";
        inherit hash;
      };
    paperMonoRegular = paperMonoFile "PaperMono-Regular.ttf" "sha256-Ew4aCbZLTxUNNMk6a3vVLWxcNRN2HR+8e+QtaDmLjBA=";
    paperMonoSemiBold = paperMonoFile "PaperMono-SemiBold.ttf" "sha256-Gx5gctnLUz5DBacHayRKoSEnElaJyTSf25d1c6Naxl4=";
    b612Regular = b612File "B612-Regular.ttf" "sha256-E53OZZEAqDv5W0hHRpbkSL7pVjHvhP09BDfO0r8zz3M=";
    b612Bold = b612File "B612-Bold.ttf" "sha256-kXSVQax7LDKLWIMrfixN+AnX4ro41io6WqP444snGBQ=";

    scriptFontSources = {
      SCRIPT_FONT_SOURCES = builtins.concatStringsSep ";" [
        "noto_sans_hebrew=${pkgs.noto-fonts}/share/fonts/noto/NotoSansHebrew.ttf"
        "noto_sans_arabic=${pkgs.noto-fonts}/share/fonts/noto/NotoSansArabic.ttf"
        "noto_sans_symbols_2=${pkgs.noto-fonts}/share/fonts/noto/NotoSansSymbols2-Regular.otf"
        "noto_emoji=${pkgs.noto-fonts-monochrome-emoji}/share/fonts/noto/NotoEmoji.ttf"
        "noto_sans_cjk=${pkgs.noto-fonts-cjk-sans}/share/fonts/opentype/noto-cjk/NotoSansCJK-VF.otf.ttc"
        "noto_sans_thai=${pkgs.noto-fonts}/share/fonts/noto/NotoSansThai.ttf"
        "noto_sans_devanagari=${pkgs.noto-fonts}/share/fonts/noto/NotoSansDevanagari.ttf"
        "noto_sans_bengali=${pkgs.noto-fonts}/share/fonts/noto/NotoSansBengali.ttf"
        "noto_sans_gurmukhi=${pkgs.noto-fonts}/share/fonts/noto/NotoSansGurmukhi.ttf"
        "noto_sans_gujarati=${pkgs.noto-fonts}/share/fonts/noto/NotoSansGujarati.ttf"
        "noto_sans_oriya=${pkgs.noto-fonts}/share/fonts/noto/NotoSansOriya.ttf"
        "noto_sans_tamil=${pkgs.noto-fonts}/share/fonts/noto/NotoSansTamil.ttf"
        "noto_sans_telugu=${pkgs.noto-fonts}/share/fonts/noto/NotoSansTelugu.ttf"
        "noto_sans_kannada=${pkgs.noto-fonts}/share/fonts/noto/NotoSansKannada.ttf"
        "noto_sans_malayalam=${pkgs.noto-fonts}/share/fonts/noto/NotoSansMalayalam.ttf"
        "noto_sans_khmer=${pkgs.noto-fonts}/share/fonts/noto/NotoSansKhmer.ttf"
        "noto_sans_myanmar=${pkgs.noto-fonts}/share/fonts/noto/NotoSansMyanmar.ttf"
        "noto_serif_tibetan=${pkgs.noto-fonts}/share/fonts/noto/NotoSerifTibetan.ttf"
        "noto_sans_balinese=${pkgs.noto-fonts}/share/fonts/noto/NotoSansBalinese.ttf"
        "noto_sans_javanese=${pkgs.noto-fonts}/share/fonts/noto/NotoSansJavanese.ttf"
        "noto_sans_sundanese=${pkgs.noto-fonts}/share/fonts/noto/NotoSansSundanese.ttf"
      ];
    };
    vectorFontSources = {
      VECTOR_FONT_SOURCES = builtins.concatStringsSep ";" [
        "paper_mono=${paperMonoRegular}"
        "paper_mono_semibold=${paperMonoSemiBold}"
        "dejavu_sans_mono=${pkgs.dejavu_fonts}/share/fonts/truetype/DejaVuSansMono.ttf"
        "jetbrains_mono=${pkgs.jetbrains-mono}/share/fonts/truetype/JetBrainsMono-Regular.ttf"
        "ibm_mono=${pkgs.ibm-plex}/share/fonts/truetype/IBMPlexMono-Regular.ttf"
        "fira_mono=${pkgs.fira-mono}/share/fonts/truetype/FiraMono-Regular.ttf"
        "commit_mono=${pkgs.commit-mono}/share/fonts/truetype/CommitMono-400-Regular.ttf"
        "iosevka=${pkgs.iosevka-bin}/share/fonts/truetype/Iosevka-Regular.ttc"
        "b612=${b612Regular}"
        "b612_bold=${b612Bold}"
        "noto_sans=${pkgs.noto-fonts}/share/fonts/noto/NotoSans.ttf"
      ];
      UNICODE_DATA_SOURCE = "${pkgs.unicode-character-database}/share/unicode";
    };

    doomgenericSource = pkgs.stdenvNoCC.mkDerivation {
      name = "doomgeneric-source";
      src = pkgs.fetchFromGitHub {
        owner = "ozkl";
        repo = "doomgeneric";
        rev = "e257a09527062bfb986b6e5e0780839b6cbd5b71";
        hash = "sha256-A25lWVT5YBFXmMB1EP91ntLvOW9UkeN9vUwopKpJHY4=";
      };
      patches = map (name: ./src/outside/doomgeneric/patches + "/${name}") (builtins.attrNames (builtins.readDir ./src/outside/doomgeneric/patches));
      dontConfigure = true;
      dontBuild = true;
      installPhase = ''
        runHook preInstall
        mkdir -p $out/libc/include/sys
        cp doomgeneric/*.h $out/
        for src in \
          dummy.c am_map.c doomdef.c doomstat.c dstrings.c d_event.c d_items.c \
          d_iwad.c d_loop.c d_main.c d_mode.c d_net.c f_finale.c f_wipe.c \
          g_game.c hu_lib.c hu_stuff.c info.c i_cdmus.c i_endoom.c i_joystick.c \
          i_scale.c i_sound.c i_system.c i_timer.c memio.c m_argv.c m_bbox.c \
          m_cheat.c m_config.c m_controls.c m_fixed.c m_menu.c m_misc.c \
          m_random.c p_ceilng.c p_doors.c p_enemy.c p_floor.c p_inter.c \
          p_lights.c p_map.c p_maputl.c p_mobj.c p_plats.c p_pspr.c p_saveg.c \
          p_setup.c p_sight.c p_spec.c p_switch.c p_telept.c p_tick.c p_user.c \
          r_bsp.c r_data.c r_draw.c r_main.c r_plane.c r_segs.c r_sky.c \
          r_things.c sha1.c sounds.c statdump.c st_lib.c st_stuff.c s_sound.c \
          tables.c v_video.c wi_stuff.c w_checksum.c w_file.c w_main.c w_wad.c \
          z_zone.c; do
          cp "doomgeneric/$src" $out/
        done
        cp ${./src/outside/doomgeneric/system}/*.c $out/
        cp ${./src/outside/doomgeneric/libc}/*.c $out/
        cp ${./src/outside/doomgeneric/libc/include}/*.h $out/libc/include/
        cp ${./src/outside/doomgeneric/libc/include/sys}/*.h $out/libc/include/sys/
        runHook postInstall
      '';
    };

    linuxGuestModules = pkgs.runCommand "linux-guest-modules" {nativeBuildInputs = [pkgs.xz];} ''
      mkdir $out
      base=${pkgs.linux.modules}/lib/modules/${pkgs.linux.modDirVersion}/kernel
      for path in drivers/virtio/virtio_ring drivers/virtio/virtio drivers/virtio/virtio_mmio drivers/char/virtio_console drivers/block/virtio_blk; do
        xz -dc $base/$path.ko.xz > $out/$(basename $path).ko
      done
    '';

    guestImages = {
      MODUS_LINUX_KERNEL_IMAGE = "${pkgs.linux}/bzImage";
      MODUS_LINUX_GUEST_BUSYBOX = "${pkgs.pkgsStatic.busybox}/bin/busybox";
      MODUS_LINUX_GUEST_MODULES = "${linuxGuestModules}";
    };

    # The external sources of the system: declared in lexicon.lex, locked
    # in pins.lex, read here by the reader of the canonical form of the lock
    # (src/md/infrastructure/host_pins.md).
    sourcePins = import ./tools/modustool/pins/pins_reader.nix {} ./pins.lex;

    outsideSources = {
      CHIBICC_SOURCE = "${chibiccSource}";
      DOOMGENERIC_SOURCE = "${doomgenericSource}";
      MODUS_FREEDOOM_WAD = "${pkgs.freedoom}/share/games/doom/freedoom1.wad";
    };

    cProgramRecipe = name: let
      folder = "${sourcePins.lexpkgs}/pkgs/${name}";
      lines = builtins.filter (line: builtins.isString line && line != "" && builtins.substring 0 1 line != "#") (builtins.split "\n" (builtins.readFile "${folder}/${name}.recipe"));
      pairs = builtins.filter (pair: pair != null) (map (line: builtins.match "([a-z_]+): (.*)" line) lines);
      valuesOf = key: map (pair: builtins.elemAt pair 1) (builtins.filter (pair: builtins.head pair == key) pairs);
      single = key: builtins.head (valuesOf key);
    in
      pkgs.stdenvNoCC.mkDerivation {
        name = "${name}-${single "version"}-source";
        src = pkgs.fetchurl {
          url = single "source";
          hash = single "source_hash";
        };
        nativeBuildInputs = lib.optional (single "unpack" == "zip") pkgs.unzip;
        sourceRoot = single "root";
        patches = map (patch: "${folder}/${patch}") (valuesOf "patch");
        dontConfigure = true;
        dontBuild = true;
        installPhase = ''
          runHook preInstall
          cp -r . $out
          runHook postInstall
        '';
      };
    cProgramSources = {
      LEXPKGS_SOURCE = "${sourcePins.lexpkgs}";
      SQLITE_SOURCE = "${cProgramRecipe "sqlite"}";
      LUA_SOURCE = "${cProgramRecipe "lua"}";
      ZSTD_SOURCE = "${cProgramRecipe "zstd"}";
    };

    # Unpatched upstream stage0-posix 1.9.1 archive for Stage 0..5 bootstrap verification.
    stage0PosixSource = pkgs.stdenvNoCC.mkDerivation {
      name = "stage0-posix-1.9.1-source";
      src = pkgs.fetchurl {
        url = "https://github.com/oriansj/stage0-posix/releases/download/Release_1.9.1/stage0-posix-1.9.1.tar.gz";
        hash = "sha256-9P3aZ13pCrA0/TRn70PN3/YbPTcvjg5cLSXRRfIkIm8=";
      };
      dontConfigure = true;
      dontBuild = true;
      installPhase = ''
        runHook preInstall
        cp -r . $out
        runHook postInstall
      '';
    };
    stage0PosixSources = {
      STAGE0_POSIX_SOURCE = "${stage0PosixSource}";
    };

    mesSource = pkgs.stdenvNoCC.mkDerivation {
      name = "mes-0.28-source";
      src = pkgs.fetchurl {
        url = "https://mirrors.kernel.org/gnu/mes/mes-0.28.tar.gz";
        hash = "sha256-ItkuC3bUE9rNLqptuGQJOSbxETiapRWkR1VdSi/weEI=";
      };
      dontConfigure = true;
      dontBuild = true;
      installPhase = ''
        runHook preInstall
        cp -r . $out
        runHook postInstall
      '';
    };
    nyaccSource = pkgs.stdenvNoCC.mkDerivation {
      name = "nyacc-1.00.2-lb1-source";
      src = pkgs.fetchurl {
        url = "https://github.com/Googulator/nyacc/releases/download/V1.00.2-lb1/nyacc-1.00.2-lb1.tar.gz";
        hash = "sha256-cIyUP4nJcpEOlUTuB3dxrL0KLA/G0zSW/hWCZN22Uyc=";
      };
      dontConfigure = true;
      dontBuild = true;
      installPhase = ''
        runHook preInstall
        cp -r . $out
        runHook postInstall
      '';
    };
    mesSources = {
      MES_SOURCE = "${mesSource}";
      NYACC_SOURCE = "${nyaccSource}";
    };

    tccSource = pkgs.stdenvNoCC.mkDerivation {
      name = "tcc-0.9.26-1147-gee75a10c-source";
      src = pkgs.fetchurl {
        url = "https://lilypond.org/janneke/tcc/tcc-0.9.26-1147-gee75a10c.tar.gz";
        hash = "sha256-a4y9Cl/tBjbU8PdjpgMke8GTXiBuHMW9pqKBi6tugZ8=";
      };
      dontConfigure = true;
      dontBuild = true;
      installPhase = ''
        runHook preInstall
        cp -r . $out
        runHook postInstall
      '';
    };
    tccSources = {
      TCC_SOURCE = "${tccSource}";
    };

    # SBOM component inventory (zero Odin, zero patched LLVM).
    sbomHashOf = fetch: {
      sha256 = builtins.convertHash {
        hash = fetch.outputHash;
        hashAlgo = "sha256";
        toHashFormat = "base16";
      };
      sha256_of =
        if (fetch.outputHashMode or null) == "flat" && (fetch.postFetch or "") == ""
        then "file"
        else "nix_output";
    };
    sbomAddress = fetch:
      builtins.replaceStrings ["mirror://kernel/" "mirror://gnu/"] ["https://cdn.kernel.org/pub/" "https://ftpmirror.gnu.org/"]
      (builtins.head (fetch.urls or [fetch.url]));
    sbomLicense = license: let
      parts = map sbomLicense license;
      simple = license.licenseType or "simple";
    in
      if builtins.isList license
      then
        (
          if builtins.elem "" parts || parts == []
          then ""
          else builtins.concatStringsSep " AND " parts
        )
      else if simple == "compound"
      then let
        inner = map sbomLicense license.licenses;
      in
        if builtins.elem "" inner
        then ""
        else "(" + builtins.concatStringsSep " ${license.operator} " inner + ")"
      else if simple == "exception"
      then let
        base = sbomLicense license.license;
      in
        if base == "" || !(license.exception ? spdxId)
        then ""
        else "${base} WITH ${license.exception.spdxId}"
      else license.spdxId or "";
    sbomSource = {
      name,
      version,
      fetch,
      type ? "library",
      license ? "",
      origin ? "source",
      dependsOn ? [],
    }:
      {
        inherit name version type license origin;
        depends_on = dependsOn;
        address = sbomAddress fetch;
        github =
          if fetch ? owner && fetch ? repo && fetch ? rev
          then {inherit (fetch) owner repo rev;}
          else null;
      }
      // sbomHashOf fetch;
    sbomDerivationSource = derivation: let
      parsed = builtins.parseDrvName (lib.removeSuffix "-source" derivation.name);
    in
      sbomSource {
        inherit (parsed) name;
        version =
          if parsed.version != ""
          then parsed.version
          else derivation.src.rev;
        fetch = derivation.src;
      };
    sbomRepositoryFile = name: fetch:
      sbomSource {
        inherit name fetch;
        type = "file";
        version = builtins.head (builtins.match "https://raw.githubusercontent.com/[^/]+/[^/]+/([0-9a-f]+)/.*" (sbomAddress fetch));
      };
    sbomPackage = {
      package,
      type ? "application",
      fetch ? package.src,
    }:
      sbomSource {
        inherit fetch type;
        origin = "package";
        name = lib.getName package;
        inherit (package) version;
        license = sbomLicense (package.meta.license or []);
      };
    sbomComponents = pkgs.writeText "modus-sbom-components.json" (builtins.unsafeDiscardStringContext (builtins.toJSON [
      (sbomSource {
        name = "formula";
        version = formulaRelease;
        type = "application";
        fetch = formulaSrc;
      })
      (sbomSource {
        name = "lex";
        version = lexRelease;
        type = "application";
        fetch = lexSrc;
      })
      (sbomDerivationSource chibiccSource)
      (sbomDerivationSource doomgenericSource)
      (sbomDerivationSource (cProgramRecipe "sqlite"))
      (sbomDerivationSource (cProgramRecipe "lua"))
      (sbomDerivationSource (cProgramRecipe "zstd"))
      (sbomDerivationSource stage0PosixSource)
      (sbomDerivationSource mesSource)
      (sbomDerivationSource nyaccSource)
      (sbomDerivationSource tccSource)
      (sbomRepositoryFile "paper-mono-regular" paperMonoRegular)
      (sbomRepositoryFile "paper-mono-semibold" paperMonoSemiBold)
      (sbomRepositoryFile "b612-regular" b612Regular)
      (sbomRepositoryFile "b612-bold" b612Bold)
      (sbomPackage {package = qemu;})
      (sbomPackage {package = pkgs.nasm;})
      (sbomPackage {package = pkgs.swtpm;})
      (sbomPackage {package = pkgs.openssl;})
      (sbomPackage {package = pkgs.zstd;})
      (sbomPackage {
        package = pkgs.OVMF;
        type = "firmware";
      })
      (sbomPackage {
        package = pkgs.linux;
        type = "operating-system";
      })
      (sbomPackage {package = pkgs.pkgsStatic.busybox;})
      (sbomPackage {
        package = pkgs.freedoom;
        type = "data";
      })
      (sbomPackage {
        package = pkgs.spleen;
        type = "file";
      })
      (sbomPackage {
        package = pkgs.noto-fonts;
        type = "file";
      })
      (sbomPackage {
        package = pkgs.unicode-character-database;
        type = "data";
      })
    ]));
    sbomList = {
      MODUS_SBOM_COMPONENTS = "${sbomComponents}";
    };

    preCommitCheck = inputs.git-hooks.lib.${system}.run {
      package = pkgs.prek;
      src = ./.;
      hooks = {
        alejandra.enable = true;
        deadnix.enable = true;
        statix.enable = true;
        check-merge-conflicts.enable = true;
      };
    };

    # Pure-Formula `modustool` static ELF64 binary (zero Odin, zero libc).
    modustoolSources = lib.fileset.toSource {
      root = ./.;
      fileset = lib.fileset.unions [
        ./tools/modustool/build.fm
        ./tools/modustool/main.fm
        ./tools/modustool/commands
        ./tools/modustool/site
        ./tools/modustool/build/browser_machine
        (lib.fileset.fileFilter (file: !(lib.hasSuffix "_test.fm" file.name)) ./src/library/modus)
        (lib.fileset.fileFilter (file: !(lib.hasSuffix "_test.fm" file.name)) ./src/library/lex)
        ./resources/fonts
      ];
    };
    modustoolBinary = pkgs.stdenvNoCC.mkDerivation {
      pname = "modustool";
      version = "0.4.1";
      src = modustoolSources;
      nativeBuildInputs = [formula];
      buildPhase = ''
        runHook preBuild
        export HOME=$TMPDIR
        formula --release --out build/tool build tools/modustool/build.fm
        runHook postBuild
      '';
      installPhase = ''
        runHook preInstall
        install -D -m 0755 build/tool/modustool $out/bin/modustool
        runHook postInstall
      '';
      meta = {
        description = "Pure-Formula build, verification, and bootstrap tool for modus";
        homepage = "https://modus.systems/";
        license = lib.licenses.mit;
        mainProgram = "modustool";
        platforms = ["x86_64-linux"];
      };
    };

    # Development shell launcher: compiles `build/tool/modustool` via Formula
    # when absent and executes it.
    modustool = pkgs.writeShellScriptBin "modustool" ''
      system="''${MODUS_SYSTEM:-$PWD}"
      if [ ! -x "$system/build/tool/modustool" ]; then
        mkdir -p "$system/build/tool"
        (cd "$system" && formula --release --out build/tool build tools/modustool/build.fm) || exit 1
      fi
      exec "$system/build/tool/modustool" "$@"
    '';

    checkFiles = lib.fileset.unions [
      ./flake.nix
      ./flake.lock
      ./lexicon.lex
      ./pins.lex
      ./CHANGELOG.md
      ./ROADMAP.md
      ./CONTRIBUTING.md
      ./changelog.d
      ./news
      ./README.md
      ./AGENTS.md
      ./LICENSE
      (lib.fileset.fileFilter (file: file.hasExt "md") ./docs)
      (lib.fileset.maybeMissing ./docs/films)
      ./resources
      ./src
      ./tools
      ./.project
    ];

    # Fast pure-Formula static check derivation (changelog, roadmap, source paths,
    # 191 module.lex manifests, zero .odin, import boundaries, facts, and SBOM).
    staticChecks = pkgs.stdenvNoCC.mkDerivation ({
        name = "modus-static-checks";
        src = lib.fileset.toSource {
          root = ./.;
          fileset = checkFiles;
        };
        nativeBuildInputs = [modustoolBinary lex];
        buildPhase = ''
          export HOME=$TMPDIR
          export LEX_BIN="${lex}/bin/lex"
          modustool check static
        '';
        installPhase = ''
          mkdir -p $out
          cp build/sbom.cdx.json $out/
          touch $out/passed
        '';
      }
      // sbomList);

    # Standalone CycloneDX 1.6 SBOM generation & verification check.
    sbomCheck = pkgs.stdenvNoCC.mkDerivation ({
        name = "modus-sbom-check";
        src = lib.fileset.toSource {
          root = ./.;
          fileset = checkFiles;
        };
        nativeBuildInputs = [modustoolBinary lex];
        buildPhase = ''
          export HOME=$TMPDIR
          export LEX_BIN="${lex}/bin/lex"
          modustool sbom --check --out=build/sbom.cdx.json
        '';
        installPhase = ''
          mkdir -p $out
          cp build/sbom.cdx.json $out/
        '';
      }
      // sbomList);

    # Outside-module SDK check: builds all 5 real outside-module examples outside
    # the repository tree against `src/library/modus` and validates v9 + `.debug`.
    sdkCheck = pkgs.stdenvNoCC.mkDerivation {
      name = "modus-sdk-check";
      src = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions [./src ./resources ./flake.nix];
      };
      nativeBuildInputs = [formula modustoolBinary];
      buildPhase = ''
        export HOME=$TMPDIR
        export FORMULA_BIN="${formula}/bin/formula"
        export FORMULA_LIBRARY="${formula}/share/formula/library"
        modustool sdk-check
      '';
      installPhase = ''
        mkdir -p $out
        touch $out/passed
      '';
    };

    # Live headless QEMU/OVMF interactive console scenario check.
    machineConsoleCheck = pkgs.stdenvNoCC.mkDerivation ({
        name = "modus-machine-console";
        src = lib.fileset.toSource {
          root = ./.;
          fileset = lib.fileset.unions [./src ./resources ./flake.nix];
        };
        nativeBuildInputs = [formula modustoolBinary pkgs.nasm pkgs.llvmPackages.lld pkgs.llvmPackages.bintools-unwrapped qemu];
        buildPhase = ''
          export HOME=$TMPDIR
          export FORMULA_BIN="${formula}/bin/formula"
          export FORMULA_LIBRARY="${formula}/share/formula/library"
          modustool machine console --timeout=60
        '';
        installPhase = ''
          mkdir -p $out
          touch $out/passed
        '';
      }
      // firmware);

    # Pure-Formula unit test suite across src/modules, src/modulus, src/runtime,
    # src/library, and tools/modustool/tests.
    unitTestsCheck = pkgs.stdenvNoCC.mkDerivation ({
        name = "modus-unit-tests";
        src = lib.fileset.toSource {
          root = ./.;
          fileset = lib.fileset.unions [
            ./src
            ./resources
            ./tools/modustool
            ./flake.nix
            ./README.md
            ./CHANGELOG.md
            ./ROADMAP.md
            ./changelog.d
            (lib.fileset.fileFilter (file: file.hasExt "md") ./docs)
          ];
        };
        nativeBuildInputs = [formula modustoolBinary pkgs.nasm pkgs.llvmPackages.lld];
        buildPhase = ''
          export HOME=$TMPDIR
          export FORMULA_BIN="${formula}/bin/formula"
          export FORMULA_LIBRARY="${formula}/share/formula/library"
          modustool test
        '';
        installPhase = ''
          mkdir -p $out
          touch $out/passed
        '';
      }
      // scriptFontSources
      // vectorFontSources);

    # Pure-Formula full OS build check: kernel.module (0 SIMD), all 187+ modules,
    # signed build/boot.image, BOOTX64.EFI, and UEFI FAT32 build/boot_volume.img.
    systemBuildCheck = pkgs.stdenvNoCC.mkDerivation {
      name = "modus-system-build";
      src = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions [./src ./resources ./flake.nix];
      };
      nativeBuildInputs = [formula modustoolBinary pkgs.nasm pkgs.llvmPackages.lld pkgs.llvmPackages.bintools-unwrapped];
      buildPhase = ''
        export HOME=$TMPDIR
        export FORMULA_BIN="${formula}/bin/formula"
        export FORMULA_LIBRARY="${formula}/share/formula/library"
        modustool build --release
      '';
      installPhase = ''
        mkdir -p $out
        cp build/boot.image build/boot_volume.img $out/
        cp build/tool/work/kernel/kernel.module build/tool/work/boot/BOOTX64.EFI $out/
      '';
    };

    # Live headless QEMU/OVMF boot check (zero Odin).
    bootRunCheck = pkgs.stdenvNoCC.mkDerivation ({
        name = "modus-boot-run";
        src = lib.fileset.toSource {
          root = ./.;
          fileset = lib.fileset.unions [./src ./resources ./flake.nix];
        };
        nativeBuildInputs = [formula modustoolBinary pkgs.nasm pkgs.llvmPackages.lld pkgs.llvmPackages.bintools-unwrapped qemu];
        buildPhase = ''
          export HOME=$TMPDIR
          export FORMULA_BIN="${formula}/bin/formula"
          export FORMULA_LIBRARY="${formula}/share/formula/library"
          modustool boot-run --timeout=30
        '';
        installPhase = ''
          mkdir -p $out
          touch $out/passed
        '';
      }
      // firmware);

    # End-to-end zero-Odin self-bootstrap + Lex Object Cache + QEMU boot proof.
    bootstrapVerifyCheck = pkgs.stdenvNoCC.mkDerivation ({
        name = "modus-bootstrap-verify";
        src = lib.fileset.toSource {
          root = ./.;
          fileset = lib.fileset.unions [./src ./resources ./pins.lex ./flake.nix];
        };
        nativeBuildInputs = buildTools ++ [modustoolBinary];
        buildPhase = ''
          export HOME=$TMPDIR
          export FORMULA_BIN="${formula}/bin/formula"
          export FORMULA_LIBRARY="${formula}/share/formula/library"
          export FORMULA_SOURCE="${formulaSrc}"
          export LEX_BIN="${lex}/bin/lex"
          modustool bootstrap-verify --timeout=30
        '';
        installPhase = ''
          mkdir -p $out
          touch $out/passed
        '';
      }
      // firmware
      // stage0PosixSources);

    # The closure of the zero-Odin toolchain that the flake builds itself.
    toolchainClosure = pkgs.linkFarm "modus-toolchain" [
      {
        name = "formula";
        path = formula;
      }
      {
        name = "lex";
        path = lex;
      }
      {
        name = "chibicc";
        path = chibiccHost;
      }
      {
        name = "qemu";
        path = qemu;
      }
      {
        name = "ovmf-tpm";
        path = ovmfWithTpm.fd;
      }
      {
        name = "modustool";
        path = modustoolBinary;
      }
    ];

    # Instant local VM runner using stock cached nixpkgs packages.
    tryModus = pkgs.writeShellApplication {
      name = "modus-try";
      runtimeInputs = [
        pkgs.coreutils
        pkgs.curl
        pkgs.jq
        pkgs.openssl
        pkgs.qemu
        pkgs.zstd
      ];
      text = ''
        set -euo pipefail
        cache_dir="''${XDG_CACHE_HOME:-$HOME/.cache}/modus/releases"
        state_dir="''${XDG_STATE_HOME:-$HOME/.local/state}/modus"
        mkdir -p "$cache_dir" "$state_dir"

        tag="''${1:-}"
        if [ -z "$tag" ]; then
          tag="$(curl -fsSL "https://api.github.com/repos/sachahjkl/modus/releases/latest" | jq -r '.tag_name')"
        fi
        if [ -z "$tag" ] || [ "$tag" = "null" ]; then
          echo "modus-try: cannot resolve latest release tag from GitHub" >&2
          exit 1
        fi

        version="''${tag#v}"
        img_name="modus-''${version}-x86_64.img.zst"
        rel_dir="$cache_dir/$tag"
        img_raw="$rel_dir/modus-''${version}-x86_64.img"
        base_url="https://github.com/sachahjkl/modus/releases/download/$tag"
        mkdir -p "$rel_dir"

        if [ ! -f "$img_raw" ]; then
          echo "modus-try: fetching $tag..."
          curl -fL --progress-bar "$base_url/$img_name" -o "$rel_dir/$img_name"
          curl -fsSL "$base_url/SHA256SUMS.txt" -o "$rel_dir/SHA256SUMS.txt"
          curl -fsSL "$base_url/SHA256SUMS.txt.sig" -o "$rel_dir/SHA256SUMS.txt.sig"

          echo "modus-try: verifying Ed25519 release signature..."
          pub_pem="$rel_dir/release_signing_key.pem"
          {
            printf '\x30\x2a\x30\x05\x06\x03\x2b\x65\x70\x03\x21\x00'
            printf '%s=' "$(tr -d '\r\n' < ${./resources/keys/release_signing_key.public})" | basenc --base64url -d
          } | openssl pkey -pubin -inform DER -outform PEM > "$pub_pem"

          printf 'modus release checksums 1\n' > "$rel_dir/signed_message"
          cat "$rel_dir/SHA256SUMS.txt" >> "$rel_dir/signed_message"
          printf '%s==' "$(tr -d '\r\n' < "$rel_dir/SHA256SUMS.txt.sig")" | basenc --base64url -d > "$rel_dir/signature.bin"

          openssl pkeyutl -verify -pubin -inkey "$pub_pem" -rawin -in "$rel_dir/signed_message" -sigfile "$rel_dir/signature.bin"
          (cd "$rel_dir" && sha256sum -c SHA256SUMS.txt)

          echo "modus-try: decompressing $img_name..."
          zstd -d -f "$rel_dir/$img_name" -o "$img_raw"
        fi

        ovmf_vars="$state_dir/ovmf_vars.fd"
        if [ ! -f "$ovmf_vars" ]; then
          cp "${pkgs.OVMF.fd}/FV/OVMF_VARS.fd" "$ovmf_vars"
          chmod u+w "$ovmf_vars"
        fi

        data_disk="$state_dir/data_disk.img"
        if [ ! -f "$data_disk" ]; then
          truncate -s 128M "$data_disk"
        fi

        scratch_disk="$state_dir/scratch_disk.img"
        if [ ! -f "$scratch_disk" ]; then
          truncate -s 32M "$scratch_disk"
        fi

        echo "modus-try: starting modus $tag in QEMU..."
        exec qemu-system-x86_64 \
          -machine q35 \
          -accel kvm \
          -accel tcg \
          -cpu max \
          -m 1024 \
          -smp 4 \
          -device isa-debug-exit,iobase=0xf4,iosize=0x04 \
          -no-reboot \
          -rtc base=utc \
          -net none \
          -netdev user,id=network \
          -device virtio-net-pci,netdev=network,disable-legacy=on,addr=0x12 \
          -drive "if=pflash,format=raw,readonly=on,file=${pkgs.OVMF.fd}/FV/OVMF_CODE.fd" \
          -drive "if=pflash,format=raw,file=$ovmf_vars" \
          -drive "if=none,id=boot,format=raw,snapshot=on,file=$img_raw" \
          -device virtio-blk-pci,drive=boot,bootindex=0 \
          -drive "if=none,id=data,format=raw,file=$data_disk" \
          -device virtio-blk-pci,drive=data,disable-legacy=on,addr=0x10 \
          -drive "if=none,id=scratch,format=raw,file=$scratch_disk" \
          -device virtio-blk-pci,drive=scratch,disable-legacy=on,addr=0x11 \
          -device virtio-rng-pci,disable-legacy=on,vectors=2,addr=0x13 \
          -device virtio-tablet-pci,disable-legacy=on,addr=0x15 \
          -vga virtio \
          -display sdl,gl=on \
          -serial stdio
      '';
    };
  in {
    formatter.${system} = pkgs.alejandra;

    lexpkgsSource = sourcePins.lexpkgs;

    packages.${system} = {
      default = modustoolBinary;
      modustool = modustoolBinary;
      inherit formula lex;
      chibicc-source = chibiccSource;
      chibicc-host = chibiccHost;
      toolchain = toolchainClosure;
      try = tryModus;
    };

    apps.${system}.try = {
      type = "app";
      program = "${tryModus}/bin/modus-try";
    };

    checks.${system} = {
      pre-commit = preCommitCheck;
      static = staticChecks;
      sbom-check = sbomCheck;
      sdk-check = sdkCheck;
      unit-tests = unitTestsCheck;
      system-build = systemBuildCheck;
      boot-run = bootRunCheck;
      machine-console = machineConsoleCheck;
      bootstrap-verify = bootstrapVerifyCheck;
      pins-reader = import ./tools/modustool/pins/pins_reader_check.nix {
        inherit pkgs;
        pinsFile = ./pins.lex;
      };
    };

    devShells.${system} = {
      default = pkgs.mkShell ({
          packages = buildTools ++ [modustool browserMachineHost pkgs.chromium pkgs.ffmpeg pkgs.sops] ++ preCommitCheck.enabledPackages;
          shellHook = ''
            ${preCommitCheck.shellHook}
            export FORMULA_BIN="''${FORMULA_BIN:-${formula}/bin/formula}"
            export FORMULA_LIBRARY="''${FORMULA_LIBRARY:-${formula}/share/formula/library}"
            export FORMULA_SOURCE="''${FORMULA_SOURCE:-${formulaSrc}}"
            export LEX_BIN="''${LEX_BIN:-${lex}/bin/lex}"
          '';
        }
        // guestImages
        // firmware
        // ownerPointerTheme
        // vectorFontSources
        // scriptFontSources
        // outsideSources
        // cProgramSources
        // stage0PosixSources
        // mesSources
        // tccSources
        // sbomList);

      release = pkgs.mkShell ({
          packages = buildTools ++ [modustoolBinary];
          FORMULA_BIN = "${formula}/bin/formula";
          FORMULA_LIBRARY = "${formula}/share/formula/library";
          FORMULA_SOURCE = "${formulaSrc}";
          LEX_BIN = "${lex}/bin/lex";
        }
        // firmware
        // scriptFontSources
        // outsideSources);

      module = pkgs.mkShell ({
          packages = buildTools ++ [modustool];
          FORMULA_BIN = "${formula}/bin/formula";
          FORMULA_LIBRARY = "${formula}/share/formula/library";
          LEX_BIN = "${lex}/bin/lex";
        }
        // outsideSources);
    };
  };
}
