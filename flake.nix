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

    # LLVM 18, the LLVM of the Odin compiler, with one commit of LLVM 21.
    # Dead store elimination of LLVM 18 shortens the stores that a later
    # store overwrites in part, in the order of a hash table keyed by the
    # addresses of the instructions in memory. The compiler allocates on
    # several threads, so those addresses change from one build to the next. With
    # debug information, each shortened store adds a debug record after a
    # shared one, so the records came in another order at each build, and
    # the LLVM IR and the object of a module were not the same bytes twice.
    # The commit keeps the order of insertion. It changes no instruction
    # (docs/REPRODUCIBLE_BUILD.md, "9. The order of dead store elimination").
    # No binary cache has this build: a machine builds LLVM once.
    llvmDeadStorePatch = pkgs.fetchpatch {
      name = "llvm-dead-store-elimination-deterministic-order.patch";
      url = "https://github.com/llvm/llvm-project/commit/c833746c6c062677a040d18d837c7fad71939171.patch";
      relative = "llvm";
      hash = "sha256-AW11MQuxd82OLePO/x7vBnE/ozUD4qUjoF3cZQ1tE7A=";
    };
    llvm = pkgs.llvmPackages_18.llvm.overrideAttrs (old: {
      patches = old.patches ++ [llvmDeadStorePatch];
      # The tests of LLVM take longer than its build. The commit is tested
      # upstream, and the full check of the system builds every module.
      doCheck = false;
    });

    # The release of Odin is pinned here, not by Nixpkgs: Nixpkgs is months
    # behind the releases of the compiler. It links the LLVM above.
    odinRelease = "dev-2026-11a";
    odin = (pkgs.odin.override {llvmPackages_18 = pkgs.llvmPackages_18 // {inherit llvm;};}).overrideAttrs (_: {
      version = odinRelease;
      src = pkgs.fetchFromGitHub {
        # The fork of this system: the release above, the option
        # `-debug-info:same-code` (docs/REPRODUCIBLE_BUILD.md, section 8), and
        # `-target:modus_amd64` with `base:runtime` and `core:` support for
        # outside modules (src/md/infrastructure/odin_core_target.md). The
        # branch is `odin-modus-target`; the commit is pinned.
        owner = "sachahjkl";
        repo = "Odin";
        rev = "746fb85303f7740eb4116af35a994712043fc0e1";
        hash = "sha256-3a7GUKh1796AXH+Aw/VZg+CCZ1IflJW75VFe/LnyqS8=";
      };
      # No patch file: the changes are commits of the fork. The patches of
      # Nixpkgs are for raylib and for Darwin, which this system does not use.
      patches = [];
      postPatch = "patchShebangs --build build_odin.sh";
      # The compiler and its base and core libraries only: no vendor library
      # is built, because no code of this system imports one.
      installPhase = ''
        runHook preInstall
        mkdir -p $out/bin $out/share
        cp odin $out/bin/odin
        cp -r base core $out/share
        wrapProgram $out/bin/odin \
          --prefix PATH : ${pkgs.lib.makeBinPath ([llvm] ++ (with pkgs.llvmPackages_18; [bintools clang lld]))} \
          --set-default ODIN_ROOT $out/share
        runHook postInstall
      '';
    });

    # Formula, the low-level compiler for modus modules and boot programs,
    # pinned at v0.3.0. Built from C with zero libc dependency alongside its
    # standard library (`share/formula/library`) and the Odin-to-Formula
    # translator (`formula-translate`) for still-unconverted packages.
    formulaRelease = "0.3.0";
    formulaSrc = pkgs.fetchFromGitHub {
      owner = "sachahjkl";
      repo = "formula";
      rev = "31fdeedc12cc86fab3969840aead1deac4fb7bbe";
      hash = "sha256-ezWaPeglPWzPR1iUnyynEHsfzRI6Y17whMvlfnBJYZw=";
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
        license = pkgs.lib.licenses.mit;
        mainProgram = "formula";
        platforms = ["x86_64-linux"];
      };
    };
    formulaTranslate = pkgs.stdenvNoCC.mkDerivation {
      pname = "formula-translate";
      version = formulaRelease;
      src = formulaSrc;
      nativeBuildInputs = [odin];
      buildPhase = ''
        runHook preBuild
        export HOME=$TMPDIR
        odin build tools/translate -out:formula-translate -vet -strict-style
        runHook postBuild
      '';
      installPhase = ''
        runHook preInstall
        install -D -m 0755 formula-translate $out/bin/formula-translate
        runHook postInstall
      '';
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

    # What tools/modustool needs on the path.
    # llc comes from the LLVM of the Odin compiler (18): Odin writes LLVM IR, and
    # llc makes each object with frame pointers.
    # openssl: its QUIC client is the peer of the test "quic-real" of modustool.
    # swtpm: the software TPM of the machines of "test trusted_boot" and
    # "test principals".
    # sbsigntool (sbsign): signs the boot program for Secure Boot.
    # virt-firmware (virt-fw-vars): enrols the certificate of the firmware
    # signing key in a variable store of the firmware, with Secure Boot on.
    # openssl also makes the firmware signing key ("modustool key new").
    # zstd: compresses the release image ("modustool release image") and
    # decompresses it for its machine of "test trusted_boot".
    # clang of LLVM 18, the one that the Odin compiler links with: it links
    # the instrumented child of the fuzzing from the objects that llc made,
    # with the flags that the compiler prints (src/md/infrastructure/fuzzing.md).
    buildTools = [odin formula formulaTranslate llvm pkgs.llvmPackages.lld pkgs.llvmPackages_18.clang pkgs.nasm qemu pkgs.coreutils pkgs.openssl pkgs.swtpm pkgs.sbsigntool pkgs.python3Packages.virt-firmware pkgs.zstd];
    # Node 24 runs the host of the browser machine: the tests of its stage
    # tracker in "modustool check", and "modustool browser-machine boot" in
    # the development shell. Only those two take it, so no other derivation
    # changes with it. The slim package: no npm.
    browserMachineHost = pkgs.nodejs-slim_24;

    # The pointer theme of the owner (docs/POINTERS.md): "Posy's Cursor", the
    # package of nixpkgs, pinned by flake.lock. Its license is CC-BY-NC-4.0,
    # which nixpkgs marks unfree and not redistributable: this one package is
    # allowed by its name. The repository holds no file of the theme: the
    # tool converts it at each build into build/pointers. Only the default
    # development shell names it: the checks and the shell of a release do
    # not, so a release image never holds it and the release workflow never
    # fetches it (src/md/infrastructure/release_image.md).
    pointerTheme =
      (import inputs.nixpkgs {
        inherit system;
        config.allowUnfreePredicate = package: inputs.nixpkgs.lib.getName package == "posy-cursors";
      }).posy-cursors;

    # The firmware of the machines of the measure and of the machine of the
    # TPM with Secure Boot off: the TPM driver without Secure Boot, so
    # without system management mode (docs/TRUSTED_BOOT.md, "The machines of
    # the TPM").
    ovmfWithTpm = pkgs.OVMF.override {tpmSupport = true;};

    # The UEFI firmware of the first machine. modustool reads these names.
    firmware = {
      OVMF_CODE = "${pkgs.OVMF.fd}/FV/OVMF_CODE.fd";
      OVMF_VARS = "${pkgs.OVMF.fd}/FV/OVMF_VARS.fd";
      # The same firmware with a TPM driver and no system management mode,
      # for the machines of the measure. Nixpkgs builds no such variant: this
      # one is built from the source of EDK II, once, then kept in the store.
      OVMF_TPM_CODE = "${ovmfWithTpm.fd}/FV/OVMF_CODE.fd";
      OVMF_TPM_VARS = "${ovmfWithTpm.fd}/FV/OVMF_VARS.fd";
      # The firmware with a TPM driver and Secure Boot (it needs the system
      # management mode of QEMU), for the machines of Secure Boot and of the
      # keys sealed by the TPM. Its
      # variable store has no key; the build writes a copy with the
      # certificate of the firmware signing key enrolled and Secure Boot on.
      OVMF_FULL_CODE = "${pkgs.OVMFFull.fd}/FV/OVMF_CODE.fd";
      OVMF_FULL_VARS = "${pkgs.OVMFFull.fd}/FV/OVMF_VARS.fd";
      # The folder of the BDF files of the font (8x16, 12x24, 16x32, 32x64), for
      # the command "font" of modustool.
      FONT_SOURCE = "${pkgs.spleen}/share/fonts/misc";
    };

    # The Xcursor folder of the pointer theme of the owner, for the build in
    # the default development shell only.
    ownerPointerTheme = {
      POINTER_THEME_SOURCE = "${pointerTheme}/share/icons/Posy_Cursor/cursors";
    };

    # The vector font candidates, for the command "vector_fonts" of modustool
    # (docs/FONTS.md): name=file, separated by ";". Only the development shell
    # has them: the build reads the subsets in resources/fonts.
    # Paper Mono is not in nixpkgs: its two files come from its repository,
    # at one commit, each checked by its hash.
    paperMonoFile = name: hash:
      pkgs.fetchurl {
        url = "https://raw.githubusercontent.com/paper-design/paper-mono/74fc5537cc1f7b39aa8cccfa7dd3822e17143cca/fonts/ttf/${name}";
        inherit hash;
      };
    # B612, the interface font (docs/FONTS.md, section 12): from its
    # repository, at one commit, each file checked by its hash.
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
      # The script fonts (src/md/features/script_fonts.md): whole files,
      # for the command "script_fonts", the system build, and the host tests of the text.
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
      # The Unicode Character Database, for the command "unicode_tables"
      # (src/md/features/written_shaping.md).
      UNICODE_DATA_SOURCE = "${pkgs.unicode-character-database}/share/unicode";
    };

    # chibicc, the C compiler of the module c_compiler: its source at one
    # commit with the patches and the files of the system, as one folder of
    # the store (src/md/infrastructure/outside_source.md). Another flake
    # calls the same file.
    chibiccSource = pkgs.callPackage ./src/outside/chibicc/chibicc.nix {};

    # doomgeneric, the Doom engine of the module doom: its source at one
    # commit, the patches of the system, and the freestanding libc and system
    # shims beside it, as one folder of the store. The tool compiles each .c
    # file at the top of the folder; DOOMGENERIC_SOURCE names it
    # (src/md/features/doom.md; src/md/infrastructure/outside_source.md).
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
        # Copy headers and portable core engine sources only. Platform backends
        # (doomgeneric_*.c, i_sdl*, i_allegro*, w_file_posix/win32) and the four
        # replaced files (doomgeneric.c, i_video.c, i_input.c, w_file_stdc.c)
        # are omitted in favour of src/outside/doomgeneric/system/*.c.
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

    # The guest image of the process linux (src/md/features/linux_shell.md):
    # the bzImage of Nixpkgs and a static busybox, of which the tool makes an
    # initial archive. The host test of the boot protocol loads the kernel,
    # and the test part linux writes both into the private store linux of
    # its data disk. No module and no system image holds them: a guest image
    # is data in a store.
    guestImages = {
      MODUS_LINUX_KERNEL_IMAGE = "${pkgs.linux}/bzImage";
      MODUS_LINUX_GUEST_BUSYBOX = "${pkgs.pkgsStatic.busybox}/bin/busybox";
      MODUS_LINUX_GUEST_MODULES = "${linuxGuestModules}";
    };

    # The kernel of Nixpkgs builds the virtio transport, its ring, the
    # console and the block device as loadable modules, so a guest that
    # reads a virtio disk or runs a shell on hvc0 loads them from its initial
    # archive. They are decompressed here: the busybox of the guest and the
    # init of a guest build then load them with init_module, with no
    # decoder of xz in the guest. The names are in the order of their
    # dependencies (tools/modustool/build/linux_guest_modules.odin).
    linuxGuestModules = pkgs.runCommand "linux-guest-modules" {nativeBuildInputs = [pkgs.xz];} ''
      mkdir $out
      base=${pkgs.linux.modules}/lib/modules/${pkgs.linux.modDirVersion}/kernel
      for path in drivers/virtio/virtio_ring drivers/virtio/virtio drivers/virtio/virtio_mmio drivers/char/virtio_console drivers/block/virtio_blk; do
        xz -dc $base/$path.ko.xz > $out/$(basename $path).ko
      done
    '';

    # The external sources of the system: declared in lexicon.lex, locked
    # in pins.lex, read here by the reader of the canonical form of the lock
    # (src/md/infrastructure/host_pins.md). Each pin is a fetch of one
    # commit, checked by its Nix archive hash.
    sourcePins = import ./tools/modustool/pins/pins_reader.nix {} ./pins.lex;

    # The folders of the store of the outside sources, for the tool: each
    # shell and the check set them. The game data of doom is one of them: the
    # main and release boot images hold freedoom1.wad of Freedoom Phase 1 in
    # the image tree (src/md/features/doom.md).
    outsideSources = {
      CHIBICC_SOURCE = "${chibiccSource}";
      DOOMGENERIC_SOURCE = "${doomgenericSource}";
      MODUS_FREEDOOM_WAD = "${pkgs.freedoom}/share/games/doom/freedoom1.wad";
    };

    # The C packages of lexpkgs that the tests of the C compiler build into
    # modules: the recipe pkgs/<name>/<name>.recipe of the pinned lexpkgs
    # names its archive, its hash, its root and its patches, and the flake
    # reads them from there, so the hash is written once. Each folder of the
    # store is the root of the archive, patched; the variables SQLITE_SOURCE,
    # LUA_SOURCE and ZSTD_SOURCE name them, and LEXPKGS_SOURCE names the tree
    # of lexpkgs for the one reader of the recipes of the tool. Only the host
    # checks, the bootstrap part and the default shell read them: no module
    # of the system build holds them.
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

    # Unpatched upstream stage0-posix 1.9.1 archive for the reference run of
    # Stage 3 of the bootstrap (hex0-seed through M1 and M2-Planet on the
    # host, src/md/features/bootstrap.md) and the bootstrap_chain machine test
    # part. Scoped to the default shell, tool unit tests, and bootstrap_chain
    # so unrelated derivations keep their store hashes.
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

    # Unpatched upstream GNU Mes 0.28 and NYACC 1.00.2-lb1 archives for the
    # reference run of Stage 4 of the bootstrap (mes-m2 and mescc). Scoped to
    # the default shell and the tool unit tests so unrelated derivations keep
    # their store hashes.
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

    # Unpatched upstream TinyCC 0.9.26-1147-gee75a10c archive for the
    # reference run of Stage 5 of the bootstrap (tcc-mes and tcc-boot0).
    # Scoped to the default shell and the tool unit tests so unrelated
    # derivations keep their store hashes.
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

    # The list of the software bill of materials (`modustool sbom`,
    # src/md/infrastructure/software_bill_of_materials.md): each source that
    # the flake fetches and each package of Nixpkgs that the build and the
    # tests use, read back from the fetch and the package, so that no
    # address, commit or hash is written twice. The values are strings of
    # the evaluation: the file depends on no package, and writing it builds
    # none.
    sbomHashOf = fetch: {
      sha256 = builtins.convertHash {
        hash = fetch.outputHash;
        hashAlgo = "sha256";
        toHashFormat = "base16";
      };
      # A flat hash with no step after the download is the hash of the file
      # at the address; any other hash is the one of the output of the fetch.
      sha256_of =
        if (fetch.outputHashMode or null) == "flat" && (fetch.postFetch or "") == ""
        then "file"
        else "nix_output";
    };
    sbomAddress = fetch:
      builtins.replaceStrings ["mirror://kernel/" "mirror://gnu/"] ["https://cdn.kernel.org/pub/" "https://ftpmirror.gnu.org/"]
      (builtins.head (fetch.urls or [fetch.url]));
    # The SPDX expression of the license of a package of Nixpkgs, or "" when
    # one of its parts has no SPDX identifier.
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
    # A source that a derivation of this flake unpacks: its name and version
    # from the name of the derivation, or its commit when the name has no
    # version.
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
    # A file of a repository at one commit: the commit is its version.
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
        name = "odin";
        version = odinRelease;
        type = "application";
        fetch = odin.src;
        dependsOn = ["llvm"];
      })
      (sbomSource {
        name = "formula";
        version = formulaRelease;
        type = "application";
        fetch = formulaSrc;
      })
      ((sbomPackage {
          package = llvm;
          fetch = llvm.monorepoSrc;
        })
        // {depends_on = ["llvm-dead-store-elimination-deterministic-order.patch"];})
      (sbomSource {
        inherit (llvmDeadStorePatch) name;
        version = builtins.head (builtins.match ".*/commit/([0-9a-f]+)[.]patch" (sbomAddress llvmDeadStorePatch));
        fetch = llvmDeadStorePatch;
        type = "file";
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

    # The command "modustool" of the development shells: it runs the
    # binary build/tool/modustool of the folder of the project, which
    # compiles itself again when the build key of its sources changes
    # (src/md/infrastructure/repository_layout.md, "The tool built once").
    # With no binary, the command compiles the first one, with the source
    # library of the project, the kernel parts (the tool reads two of
    # them) and the source library of the tool, whose packages import
    # each other through it, and the custom attribute log_fact of a fact
    # type, into a file of its own that it then moves: a compile that
    # stops leaves no binary that cannot run.
    # With MODUS_SYSTEM set, the folder of the project is that folder and
    # the command runs where it is typed: the folder of another project,
    # for the command "module-build"
    # (docs/TOOLS.md, "A module from a source outside the repository").
    modustool = pkgs.writeShellScriptBin "modustool" ''
      system="''${MODUS_SYSTEM:-$PWD}"
      if [ ! -x "$system/build/tool/modustool" ]; then
        mkdir -p "$system/build/tool"
        # The compiler reads the paths of the tool from the folder of the system.
        (cd "$system" && odin build tools/modustool -vet -collection:modus=src/library/modus -collection:driver=src/library/driver -collection:lex=src/library/lex -collection:internal=src/library/internal -collection:modulus=src/modulus -collection:modustool=tools/modustool -custom-attribute:log_fact,enum_getters,member_texts,parameter_ranges,parameter_choices,parameter_instances -out:build/tool/modustool.first && mv build/tool/modustool.first build/tool/modustool) || exit 1
      fi
      exec "$system/build/tool/modustool" "$@"
    '';

    # The files that the compile of the tool reads in the repository: the
    # sources of its package, of the two source libraries, of the kernel parts
    # (each folder under src/modulus, not the kernel), and the fonts
    # that a fuzz target loads. A host test is not a source of the binary:
    # its name ends with _test, before the suffixes of a platform that the
    # compiler reads (blend_vectors_test_amd64.odin).
    sourcesOfOdin = inputs.nixpkgs.lib.fileset.fileFilter (file: file.hasExt "odin" && builtins.match ".*_test(_[a-z0-9]+)*\\.odin" file.name == null);
    sourcesOfSystem = inputs.nixpkgs.lib.fileset.fileFilter (file: (file.hasExt "odin" || file.hasExt "fm") && builtins.match ".*_test(_[a-z0-9]+)*\\.(odin|fm)" file.name == null);
    # The module descriptions: the file module.lex of each module folder.
    # Each command that builds, checks or tests modules reads them all
    # (src/md/features/module_descriptions.md), so a narrow source of such a
    # derivation holds them beside its Odin files.
    moduleDescriptions = inputs.nixpkgs.lib.fileset.fileFilter (file: file.name == "module.lex") ./src;
    kernelParts = map (name: ./src/modulus + "/${name}") (builtins.attrNames (inputs.nixpkgs.lib.filterAttrs (_: type: type == "directory") (builtins.readDir ./src/modulus)));
    # The cryptography of the library links the memory procedures of the
    # host in assembly, which nasm assembles at the compile of the tool; that
    # file includes the memory procedures of the system.
    toolSources = inputs.nixpkgs.lib.fileset.unions ([(sourcesOfOdin ./tools/modustool) ./tools/modustool/build/browser_machine (sourcesOfOdin ./src/library) (inputs.nixpkgs.lib.fileset.fileFilter (file: file.hasExt "asm") ./src/runtime) ./resources/fonts/commit_mono.ttf ./resources/fonts/b612.ttf ./resources/fonts/b612_bold.ttf ./resources/fonts/paper_mono.ttf ./resources/fonts/paper_mono_semibold.ttf ./resources/fonts/noto_sans.ttf] ++ map sourcesOfOdin kernelParts);

    # The tool as a derivation of its own, from a set of its sources: Nix
    # builds it again only when a file of the set changes. It never
    # compiles itself: its sources are the inputs of the derivation.
    # -show-timings prints the time of each phase of the compiler in the
    # log of the build, as a measure.
    toolBinaryOf = name: fileset:
      pkgs.stdenvNoCC.mkDerivation {
        inherit name;
        src = inputs.nixpkgs.lib.fileset.toSource {
          root = ./.;
          inherit fileset;
        };
        nativeBuildInputs = [odin pkgs.nasm];
        buildPhase = ''
          export HOME=$TMPDIR
          odin build tools/modustool -vet -collection:modus=src/library/modus -collection:driver=src/library/driver -collection:lex=src/library/lex -collection:internal=src/library/internal -collection:modulus=src/modulus -collection:modustool=tools/modustool -custom-attribute:log_fact,enum_getters,member_texts,parameter_ranges,parameter_choices,parameter_instances -define:TOOL_BUILDS_ITSELF=false -show-timings -out:modustool
        '';
        installPhase = ''
          install -D modustool $out/bin/modustool
        '';
      };

    # The whole tool: the check, the release shell and the package run it.
    modustoolBinary = toolBinaryOf "modustool" toolSources;

    # Minimal binaries for narrow Nix check derivations: each compiles only the
    # tool packages it imports, so edits to unrelated packages (site, machine,
    # cache_server, docs, news, ROADMAP.md) never rebuild or invalidate them.
    narrowToolBinaryOf = name: targetPackage: binaryName: fileset:
      pkgs.stdenvNoCC.mkDerivation {
        inherit name;
        src = inputs.nixpkgs.lib.fileset.toSource {
          root = ./.;
          inherit fileset;
        };
        nativeBuildInputs = [odin pkgs.nasm];
        buildPhase = ''
          export HOME=$TMPDIR
          odin build ${targetPackage} -vet -collection:modus=src/library/modus -collection:driver=src/library/driver -collection:lex=src/library/lex -collection:internal=src/library/internal -collection:modulus=src/modulus -collection:modustool=tools/modustool -custom-attribute:log_fact,enum_getters,member_texts,parameter_ranges,parameter_choices,parameter_instances -show-timings -out:${binaryName}
        '';
        installPhase = ''
          install -D ${binaryName} $out/bin/${binaryName}
        '';
      };

    fuzzToolSources = inputs.nixpkgs.lib.fileset.unions ([(sourcesOfOdin ./tools/modustool/foundation) (sourcesOfOdin ./tools/modustool/resources) (sourcesOfOdin ./tools/modustool/build) ./tools/modustool/build/browser_machine (sourcesOfOdin ./tools/modustool/fuzz) (sourcesOfOdin ./tools/modustool/fuzz_runner) (sourcesOfOdin ./src/library) (inputs.nixpkgs.lib.fileset.fileFilter (file: file.hasExt "asm") ./src/runtime) ./resources/fonts/commit_mono.ttf ./resources/fonts/b612.ttf ./resources/fonts/b612_bold.ttf ./resources/fonts/paper_mono.ttf ./resources/fonts/paper_mono_semibold.ttf ./resources/fonts/noto_sans.ttf] ++ map sourcesOfOdin kernelParts);
    fuzzToolBinary = narrowToolBinaryOf "modustool-fuzz-runner" "tools/modustool/fuzz_runner" "modustool-fuzz-runner" fuzzToolSources;

    reproToolSources = inputs.nixpkgs.lib.fileset.unions ([(sourcesOfOdin ./tools/modustool/foundation) (sourcesOfOdin ./tools/modustool/resources) (sourcesOfOdin ./tools/modustool/build) ./tools/modustool/build/browser_machine (sourcesOfOdin ./tools/modustool/checks) (sourcesOfOdin ./tools/modustool/repro_runner) (sourcesOfOdin ./src/library) (inputs.nixpkgs.lib.fileset.fileFilter (file: file.hasExt "asm") ./src/runtime)] ++ map sourcesOfOdin kernelParts);
    reproToolBinary = narrowToolBinaryOf "modustool-repro-runner" "tools/modustool/repro_runner" "modustool-repro-runner" reproToolSources;

    # The files of the scenario of each test part, by their names in the
    # folder of the machine test (tools/modustool/machine/test_part_files.json).
    # A file that no part names is of the core of the tool.
    machineToolFolder = ./tools/modustool/machine;
    testPartFiles = builtins.fromJSON (builtins.readFile ./tools/modustool/machine/test_part_files.json);
    partFilesOf = names: map (name: machineToolFolder + "/${name}") names;
    everyPartFile = partFilesOf (inputs.nixpkgs.lib.unique (builtins.concatLists (builtins.attrValues testPartFiles)));
    toolCoreSources = inputs.nixpkgs.lib.fileset.difference toolSources (inputs.nixpkgs.lib.fileset.unions everyPartFile);

    # The binary of the tool of one test part: the core and the files of that
    # part alone. A part registers its run from its own files, so the binary
    # runs that part only, and a change of the scenario of one part builds
    # the binary of that part only
    # (src/md/infrastructure/full_check.md, "A binary of the tool for each part").
    partToolBinaries = builtins.mapAttrs (part: names:
      toolBinaryOf "modustool-part-${part}" (inputs.nixpkgs.lib.fileset.unions ([toolCoreSources] ++ partFilesOf names)))
    testPartFiles;

    # Core-only tool binary for capturing the usable-boot QMP VM snapshot:
    # contains MAIN_BOOT_PRELUDE and no scenario files, so editing any scenario
    # file never invalidates the cached usable-boot snapshot derivation.
    bootSnapshotToolBinary = toolBinaryOf "modustool-boot-snapshot" toolCoreSources;

    # The check `boot-test` is the join of several derivations, so that Nix
    # runs again only what a change reaches: a whole build that gives the
    # test inputs, the test inputs named by the hash of their bytes, one
    # derivation for each test part, and the host checks. It is the one run
    # of the machine test of the full check: its output holds the pictures
    # and the logs, which `modustool screenshots` takes from the store
    # (src/md/infrastructure/full_check.md, "The derivations of the check").
    lib = inputs.nixpkgs.lib;

    # The files that a build or a check can read: the host tests of
    # `modustool site` read README.md, flake.lock and the Markdown documents;
    # the check of the source paths in the documents reads AGENTS.md too;
    # `modustool news check` reads news/, and the film that a news entry names
    # (docs/films: absent in a tree where no entry names a film); the check of
    # the font of the name of the mark reads LICENSE, whose text the font
    # carries; the build reads the guides for the pages of the manual.
    checkFiles = lib.fileset.unions [./flake.nix ./flake.lock ./lexicon.lex ./pins.lex ./CHANGELOG.md ./ROADMAP.md ./CONTRIBUTING.md ./changelog.d ./news ./README.md ./AGENTS.md ./LICENSE (lib.fileset.fileFilter (file: file.hasExt "md") ./docs) (lib.fileset.maybeMissing ./docs/films) ./resources ./src ./tools ./.project];

    # Narrow source set for systemBuild and reproducibleCheck: only src/
    # (excluding src/md and host tests), resources/, and docs/**/*.md needed
    # for manual_pages. Edits to flake.nix, README, CHANGELOG, changelog.d,
    # news, ROADMAP, AGENTS, host tests, intent files, or unrelated tool
    # packages never invalidate systemBuild or reproducibleCheck.
    isTestFile = file: builtins.match ".*_test(_[a-z0-9]+)*\\.(odin|fm)" file.name != null;
    systemBuildSrc = lib.fileset.toSource {
      root = ./.;
      fileset = lib.fileset.unions [
        (lib.fileset.difference (lib.fileset.unions [./src ./resources]) (lib.fileset.unions [./src/md (lib.fileset.fileFilter isTestFile ./src)]))
        (lib.fileset.fileFilter (file: file.hasExt "md") ./docs)
      ];
    };

    # Lightweight manifest of ordered test part names from the core tool
    # binary, decoupled from systemBuild.
    testPartsManifest = pkgs.stdenvNoCC.mkDerivation {
      name = "modus-test-parts-manifest";
      dontUnpack = true;
      nativeBuildInputs = [bootSnapshotToolBinary];
      buildPhase = ''
        touch flake.nix
        mkdir -p $out
        modustool test_parts_json $out/test_parts.json
      '';
      dontInstall = true;
    };

    # A whole build of the system from systemBuildSrc alone, writing
    # $out/test_inputs, its Nix hash, and $out/repro_hashes.txt (consumed by
    # reproducibleCheck so Nix builds the system twice across two independent
    # sandboxes instead of three times).
    systemBuild = pkgs.stdenvNoCC.mkDerivation ({
        name = "modus-system-build";
        src = systemBuildSrc;
        nativeBuildInputs = buildTools ++ [reproToolBinary pkgs.nix];
        buildPhase = ''
          export HOME=$TMPDIR
          mkdir -p build tools/modustool
          touch flake.nix
        '';
        installPhase = ''
          mkdir -p $out
          modustool-repro-runner system-build $out
          nix-hash --type sha256 --base32 $out/test_inputs | tr -d '\n' > $out/test_inputs.sha256
        '';
      }
      // firmware
      // scriptFontSources
      // outsideSources);

    # The test inputs as a fixed-output derivation: Nix names it by the hash
    # of its bytes, which the evaluation reads from systemBuild (an import
    # from a derivation). A derivation that depends on it depends on that
    # hash alone: two trees whose builds give the same bytes give one
    # testInputs, and Nix runs no part again.
    testInputs = pkgs.stdenvNoCC.mkDerivation {
      name = "modus-test-inputs";
      outputHashMode = "recursive";
      outputHashAlgo = "sha256";
      outputHash = builtins.readFile "${systemBuild}/test_inputs.sha256";
      buildCommand = "cp -r ${systemBuild}/test_inputs $out";
    };

    # The names of the test parts: the table of the tool is the one list.
    testPartNames = builtins.fromJSON (builtins.readFile "${testPartsManifest}/test_parts.json");

    # What a test part reads of the sources at its run: the sources of the
    # system and the resources, with no host test and no intent file, so a
    # change of a test or of a design runs no machine again.
    partSources = lib.fileset.toSource {
      root = ./.;
      fileset = lib.fileset.difference (lib.fileset.unions [./src ./resources]) (lib.fileset.unions [./src/md (lib.fileset.fileFilter isTestFile ./src)]);
    };

    # Usable-boot QMP VM snapshot captured once per testInputs build and
    # restored by each of the 10 parallel main_* shard derivations so they skip
    # repeated UEFI/kernel/compositor cold boots (src/md/infrastructure/fast_build.md).
    bootSnapshot = pkgs.stdenvNoCC.mkDerivation ({
        name = "modus-boot-snapshot";
        src = partSources;
        nativeBuildInputs = buildTools ++ [bootSnapshotToolBinary];
        requiredSystemFeatures = ["kvm"];
        # The snapshot holds the state of the processor of its host: a
        # loadvm on another vendor or model fails, so each host captures
        # its own (src/md/infrastructure/fast_build.md).
        allowSubstitutes = false;
        buildPhase = ''
          export HOME=$TMPDIR
          touch flake.nix
          modustool boot-snapshot $out from ${testInputs}
        '';
        dontInstall = true;
      }
      // firmware
      // outsideSources);

    # One derivation for each test part: the part alone, on the test inputs,
    # with no build, with the binary of the tool of that part. Each of the 10
    # main_* shards restores the captured usable-boot QMP snapshot from
    # bootSnapshot. The tool needs the mark of the root of the repository,
    # flake.nix, which the part does not read: an empty file stands for it, so
    # a change of the flake file runs no part again. A part that the manifest
    # of the scenario files does not name stops the evaluation here, with its
    # name.
    machineTestPart = part: let
      usesBootSnapshot = lib.hasPrefix "main_" part;
      testArgs =
        if usesBootSnapshot
        then "${part} from ${testInputs} snapshot ${bootSnapshot}"
        else "${part} from ${testInputs}";
    in
      pkgs.stdenvNoCC.mkDerivation ({
          name = "machine-test-${part}";
          src = partSources;
          # The part browser_machine boots the Web Console in headless
          # Chromium, and fails without it.
          nativeBuildInputs = buildTools ++ [partToolBinaries.${part}] ++ lib.optional (part == "browser_machine") pkgs.chromium;
          # /dev/kvm in the sandbox. Without it QEMU falls back to TCG, which
          # takes every register write: the self test of a refused register
          # then fails, and the thread counters have nothing to try
          # (src/md/features/processor_counters.md).
          requiredSystemFeatures = ["kvm"];
          buildPhase = ''
            export HOME=$TMPDIR
            touch flake.nix
            modustool test ${testArgs}
          '';
          # The logs of the machines, the times of the part, the count of
          # its checks, and its pictures.
          installPhase = ''
            mkdir -p $out/logs $out/screenshots
            cp build/*.txt $out/logs/
            find build/screenshots -maxdepth 1 -name '*.png' -exec cp {} $out/screenshots/ \;
          '';
        }
        // guestImages
        // firmware
        // outsideSources
        // lib.optionalAttrs (part == "bootstrap") cProgramSources
        // lib.optionalAttrs (part == "bootstrap_chain") stage0PosixSources);
    testParts = lib.genAttrs testPartNames machineTestPart;

    # The names of the pictures of docs/screenshots, not their bytes: the
    # checks read which pictures exist and that each is a PNG with a size
    # (the README, the news, the pages of the site), so the build writes one
    # PNG of one pixel under each name. `modustool screenshots` writes new
    # bytes into these files at each run; with the names only, the source of
    # the check stays the same, so the check that it built stays in the store
    # whatever the order of the two commands of the full check. A new name is
    # a new source.
    screenshotNames = builtins.filter (name: inputs.nixpkgs.lib.hasSuffix ".png" name) (builtins.attrNames (builtins.readDir ./docs/screenshots));

    # Fast static checks (~5 s): odin check -vet, imports, wasm64p32 kernel
    # check, rule checks, and every source and document check. Runs as its own
    # derivation so syntax, rule, and document faults fail in seconds.
    staticChecks = pkgs.stdenvNoCC.mkDerivation {
      name = "modus-static-checks";
      src = lib.fileset.toSource {
        root = ./.;
        fileset = checkFiles;
      };
      inherit screenshotNames;
      inherit (sbomList) MODUS_SBOM_COMPONENTS;
      nativeBuildInputs = [odin modustoolBinary];
      buildPhase = ''
        export HOME=$TMPDIR
        mkdir -p build docs/screenshots
        for name in $screenshotNames; do
          echo iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg== | base64 -d > "docs/screenshots/$name"
        done
        modustool check static
      '';
      installPhase = ''
        mkdir -p $out/logs
        cp build/checks_passed.txt $out/logs/
      '';
      passthru = {
        inherit systemUnitTests toolUnitTests reproducibleCheck scenarioWaitsCheck;
        fuzz1 = builtins.elemAt fuzzChecks 0;
        fuzz2 = builtins.elemAt fuzzChecks 1;
        fuzz3 = builtins.elemAt fuzzChecks 2;
        fuzz4 = builtins.elemAt fuzzChecks 3;
      };
    };

    # System host unit tests (all src/* folders of HOST_TEST_FOLDERS): narrow
    # inputs exclude docs, news, ROADMAP, CHANGELOG, README, AGENTS, and
    # unrelated tool packages.
    systemUnitTests = pkgs.stdenvNoCC.mkDerivation ({
        name = "modus-system-host-tests";
        src = lib.fileset.toSource {
          root = ./.;
          fileset = lib.fileset.difference (lib.fileset.unions [./src ./resources]) ./src/md;
        };
        nativeBuildInputs = buildTools ++ [reproToolBinary];
        buildPhase = ''
          export HOME=$TMPDIR
          mkdir -p build
          touch flake.nix
          modustool-repro-runner host-tests-system
        '';
        installPhase = ''
          mkdir -p $out/logs
          cp build/checks_passed.txt $out/logs/
        '';
      }
      // firmware
      // vectorFontSources
      // scriptFontSources
      // outsideSources
      // cProgramSources);

    # Tool host unit tests (tools/modustool/* folders and browser machine Node
    # tests): keeps the repository files that site, news, roadmap, source-path,
    # and build tests read, excluding changelog.d.
    toolUnitTests = pkgs.stdenvNoCC.mkDerivation ({
        name = "modus-tool-host-tests";
        src = lib.fileset.toSource {
          root = ./.;
          fileset = lib.fileset.difference checkFiles ./changelog.d;
        };
        inherit screenshotNames;
        nativeBuildInputs = buildTools ++ [modustoolBinary browserMachineHost];
        buildPhase = ''
          export HOME=$TMPDIR
          mkdir -p build docs/screenshots
          for name in $screenshotNames; do
            echo iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg== | base64 -d > "docs/screenshots/$name"
          done
          modustool check host_tests tool
        '';
        installPhase = ''
          mkdir -p $out/logs
          cp build/checks_passed.txt $out/logs/
        '';
      }
      // firmware
      // vectorFontSources
      // scriptFontSources
      // outsideSources
      // cProgramSources
      // stage0PosixSources
      // mesSources
      // tccSources);

    # Sharded fuzzing (4 balanced strided shards): narrow inputs include only
    # the fuzz runner sources, library/kernel-part sources, font fixtures, and
    # fuzzing corpus, so edits to site, cache_server, machine scenarios, docs,
    # news, ROADMAP, or src/modules never invalidate the fuzz shards.
    fuzzShardCount = 4;
    fuzzCheckSrc = lib.fileset.toSource {
      root = ./.;
      fileset = lib.fileset.unions [fuzzToolSources ./tools/modustool/fuzz/fuzzing_corpus];
    };
    fuzzChecks = map (shard:
      pkgs.stdenvNoCC.mkDerivation ({
          name = "modus-fuzz-${toString shard}";
          src = fuzzCheckSrc;
          nativeBuildInputs = [odin llvm pkgs.llvmPackages.lld pkgs.llvmPackages_18.clang pkgs.nasm pkgs.coreutils fuzzToolBinary];
          buildPhase = ''
            export HOME=$TMPDIR
            mkdir -p build
            touch flake.nix
            modustool-fuzz-runner check-fuzz ${toString shard} ${toString fuzzShardCount}
          '';
          installPhase = ''
            mkdir -p $out/logs
            cp build/checks_passed.txt $out/logs/
          '';
        }
        // scriptFontSources))
    [1 2 3 4];

    # Reproducible second build and debug-object check: builds once in a
    # fresh independent Nix sandbox from systemBuildSrc and compares every
    # output BLAKE3 digest against systemBuild/repro_hashes.txt, then checks
    # debug objects and -debug-info:same-code.
    reproducibleCheck = pkgs.stdenvNoCC.mkDerivation ({
        name = "modus-reproducible-build";
        src = systemBuildSrc;
        nativeBuildInputs = buildTools ++ [reproToolBinary];
        buildPhase = ''
          export HOME=$TMPDIR
          # library_imports_check walks tools/ during build_system; staticChecks
          # checks every real tool source, so an empty tools/modustool keeps
          # this derivation independent of tool edits.
          mkdir -p build tools/modustool
          touch flake.nix
          modustool-repro-runner reproducible-build ${systemBuild}/repro_hashes.txt
        '';
        installPhase = ''
          mkdir -p $out/logs
          cp build/*.txt $out/logs/
        '';
      }
      // firmware
      // scriptFontSources
      // outsideSources);

    # Scenario fact-wait check against the built module catalog in testInputs
    # without triggering another build.
    scenarioWaitsCheck = pkgs.stdenvNoCC.mkDerivation {
      name = "modus-scenario-waits";
      src = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions [(sourcesOfOdin ./tools/modustool) (sourcesOfSystem ./src/modules) (sourcesOfSystem ./src/library) moduleDescriptions];
      };
      nativeBuildInputs = [modustoolBinary];
      buildPhase = ''
        export HOME=$TMPDIR
        touch flake.nix
        modustool fact_waits from ${testInputs}
      '';
      installPhase = ''
        mkdir -p $out/logs
        cp build/checks_passed.txt $out/logs/
      '';
    };

    # Join of all host check sub-derivations into the single logs/ layout that
    # bootTest, test_join, screenshots, part_cache, and failed_parts expect.
    hostCheckParts = [staticChecks systemUnitTests toolUnitTests reproducibleCheck scenarioWaitsCheck] ++ fuzzChecks;
    hostChecks = pkgs.stdenvNoCC.mkDerivation {
      name = "modus-host-checks";
      dontUnpack = true;
      buildPhase = ''
        mkdir -p $out/logs
        total=0
        for part in ${lib.concatMapStringsSep " " toString hostCheckParts}; do
          count=$(cat "$part/logs/checks_passed.txt")
          total=$((total + count))
          for file in "$part"/logs/*.txt; do
            name=$(basename "$file")
            if [ "$name" = "checks_passed.txt" ]; then
              continue
            fi
            if [ -e "$out/logs/$name" ]; then
              echo "duplicate host check log: $name" >&2
              exit 1
            fi
            cp "$file" "$out/logs/$name"
          done
        done
        printf '%d\n' "$total" > "$out/logs/checks_passed.txt"
      '';
      dontInstall = true;
    };

    # Strided 4-way machine-test shards for CI runners (plan value of 4
    # runners, matching fuzzChecks; index % 4 over the longest-first
    # testPartNames list). Keeps ci.yml free of sharding logic while local
    # `nix flake check` still builds bootTest whole.
    machineShardCount = 4;
    machineShardParts = shard:
      builtins.map (entry: entry.name) (
        builtins.filter (entry: lib.mod entry.index machineShardCount == shard - 1) (
          lib.imap0 (index: name: {inherit index name;}) testPartNames
        )
      );
    machineShard = shard: let
      names = machineShardParts shard;
    in
      pkgs.stdenvNoCC.mkDerivation {
        name = "modus-machine-shard-${toString shard}";
        dontUnpack = true;
        buildPhase = ''
          mkdir -p $out/logs
          printf '%s\n' ${lib.concatMapStringsSep " " lib.escapeShellArg names} > $out/logs/parts.txt
          for part in ${lib.concatMapStringsSep " " (name: toString testParts.${name}) names}; do
            test -d "$part/logs"
          done
        '';
        dontInstall = true;
        passthru = {
          parts = names;
        };
      };
    machineShards = {
      shard1 = machineShard 1;
      shard2 = machineShard 2;
      shard3 = machineShard 3;
      shard4 = machineShard 4;
    };

    # The join of the host checks and of every test part, in the layout that
    # `modustool screenshots` reads: logs/ and screenshots/. The tool refuses
    # a join that lacks a part, or where two parts wrote one file.
    # partOutputs and partDerivations are read by `modustool screenshots` (the
    # parts that Nix takes from the store), `modustool part_cache` (the
    # proof that a change of a document runs no part again) and `modustool
    # failed_parts` (the parts that failed, after a build with --keep-going).
    bootTest = pkgs.stdenvNoCC.mkDerivation {
      name = "kernel-boot-test";
      dontUnpack = true;
      nativeBuildInputs = [modustoolBinary];
      buildPhase = ''
        touch flake.nix
        modustool test_join $out ${hostChecks} ${lib.concatMapStringsSep " " (part: "${part}=${testParts.${part}}") testPartNames}
      '';
      dontInstall = true;
      passthru = {
        inherit hostChecks systemBuild bootSnapshot machineShards;
        partOutputs = lib.mapAttrs (_: partCheck: partCheck.outPath) testParts;
        partDerivations = lib.mapAttrs (_: partCheck: partCheck.drvPath) testParts;
        # The binary of the tool of each part. Its evaluation builds nothing:
        # `modustool part_cache` compares these without a whole build.
        partToolDerivations = lib.mapAttrs (_: binary: binary.drvPath) partToolBinaries;
        systemBuildDerivation = systemBuild.drvPath;
        bootSnapshotDerivation = bootSnapshot.drvPath;
        bootSnapshotOutput = bootSnapshot.outPath;
        # `modustool failed_parts` lists the host checks beside the parts.
        hostChecksOutput = hostChecks.outPath;
        hostChecksDerivation = hostChecks.drvPath;
      };
    };
    # The closure of the toolchain that the flake builds itself: the check
    # workflow pushes it to cache.froment.software with each build.
    toolchainClosure = pkgs.linkFarm "modus-toolchain" [
      {
        name = "odin";
        path = odin;
      }
      {
        name = "formula";
        path = formula;
      }
      {
        name = "formula-translate";
        path = formulaTranslate;
      }
      {
        name = "llvm";
        path = llvm;
      }
      {
        name = "llvm-lib";
        path = llvm.lib;
      }
      {
        name = "llvm-dev";
        path = llvm.dev;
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

    # Instant local VM runner using only stock cached nixpkgs packages (zero
    # LLVM, Odin, or custom QEMU compilation). Fetches the latest signed
    # release image, verifies its Ed25519 signature against the repository's
    # release signing public key, and boots it in QEMU.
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

    # The tree of the input lexpkgs, as pins.lex locks it.
    lexpkgsSource = sourcePins.lexpkgs;

    packages.${system} = {
      default = modustoolBinary;
      modustool = modustoolBinary;
      inherit formula;
      chibicc-source = chibiccSource;
      chibicc-host = pkgs.callPackage ./src/outside/chibicc/chibicc_host.nix {};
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
      # The reader of pins.lex on fixtures, with a stub fetch: no network.
      pins-reader = import ./tools/modustool/pins/pins_reader_check.nix {
        inherit pkgs;
        pinsFile = ./pins.lex;
      };
      boot-test = bootTest;
    };

    devShells.${system} = {
      default = pkgs.mkShell ({
          # ffmpeg: the command "film" of modustool. sops: the keys of the
          # publisher in secrets/production.yaml (secrets/README.md).
          # chromium: the test part browser_machine boots the Web Console in it.
          packages = buildTools ++ [modustool browserMachineHost pkgs.chromium pkgs.ffmpeg pkgs.sops] ++ preCommitCheck.enabledPackages;
          shellHook = ''
            ${preCommitCheck.shellHook}
            export FORMULA_NIX_DEFAULT_BIN="${formula}/bin/formula"
            export FORMULA_NIX_DEFAULT_LIBRARY="${formula}/share/formula/library"
            if [ -z "''${FORMULA_SOURCE:-}" ]; then
              export FORMULA_BIN="''${FORMULA_BIN:-${formula}/bin/formula}"
              export FORMULA_LIBRARY="''${FORMULA_LIBRARY:-${formula}/share/formula/library}"
            fi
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

      # The shell of the release workflow: the build tools and the firmware,
      # with no pointer theme of the owner and no hook. `modustool release
      # image` makes the theme of the system only in any shell; this shell
      # also keeps the workflow from fetching the theme of the owner. Its
      # tool is the binary of the check, built from the same sources.
      release = pkgs.mkShell ({
          packages = buildTools ++ [modustoolBinary];
        }
        // firmware
        // scriptFontSources
        // outsideSources);

      # The shell of a developer who builds a module of their own project:
      # the build tools and the command "modustool", with no hook of this
      # repository. The default shell installs the hooks of this repository
      # in the repository where it starts.
      module = pkgs.mkShell ({
          packages = buildTools ++ [modustool];
        }
        // outsideSources);
    };
  };
}
