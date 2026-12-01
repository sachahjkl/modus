# chibicc, the C compiler of the module c_compiler: its source at one
# commit, the patches of the system, and the files of the system beside it,
# as one folder of the store. The tool compiles each .c file at the top of
# the folder; the variable CHIBICC_SOURCE names it
# (src/md/infrastructure/outside_source.md). The repository holds no source
# file of the work. The include files of chibicc become a C table, so the
# module reads no file.
#
# The paths are relative to this file, so another flake builds the same
# folder with `pkgs.callPackage "${modusSource}/src/outside/chibicc/chibicc.nix" {}`.
{
  stdenvNoCC,
  fetchFromGitHub,
}:
stdenvNoCC.mkDerivation {
  name = "chibicc-source";
  src = fetchFromGitHub {
    owner = "rui314";
    repo = "chibicc";
    rev = "90d1f7f199cc55b13c7fdb5839d1409806633fdb";
    hash = "sha256-sGSPQv9JPXTnyv+7CnmzWq1objCJRctK4wKII8GM26s=";
  };
  # The patches, in the order of their names.
  patches = map (name: ./patches + "/${name}") (builtins.attrNames (builtins.readDir ./patches));
  dontConfigure = true;
  dontBuild = true;
  installPhase = ''
    runHook preInstall
    mkdir -p $out/libc/include $out/self_host
    # main.c is not copied: the entry of the system takes its place.
    cp chibicc.h codegen.c hashmap.c parse.c preprocess.c strings.c tokenize.c type.c unicode.c $out/
    cp ${./system}/* $out/
    cp ${./libc}/*.c $out/
    cp ${./libc/include}/*.h $out/libc/include/
    # The units that chibicc compiles in when it builds itself, and the
    # module of clang does not: `modustool c-self-host` reads them.
    cp ${./self_host}/* $out/self_host/
    {
      echo '// This file is the output of the flake: the include files of chibicc, as a table.'
      echo '#include "include_table.h"'
      echo 'const Include_File include_files[] = {'
      for header in include/*.h; do
        echo "  {\"$header\","
        sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/^/    "/' -e 's/$/\\n"/' "$header"
        echo '  },'
      done
      echo '  {0, 0},'
      echo '};'
    } > $out/include_table.c
    runHook postInstall
  '';
}
