# chibicc as a compiler of the host: the upstream driver (main.c), which
# writes GNU assembly and calls the assembler and the linker of the host,
# with the patches of the system that do not depend on the assembly of modus
# or on its system files. Another project (formula) builds C with it and
# calls it by its full path, so it holds no list of patches of its own.
#
# The patches are the ones of chibicc.nix by name, so a fix of chibicc lands
# in both builds at once:
#   0002 reproducible dates, 0006 a long double is a double, 0007 static
#   assert, 0008 include guard nesting, 0009 the class of an argument, 0010
#   the result of a large struct.
# Left out, each for its reason:
#   0001 the headers of the thin libc: the host build uses the headers of
#   chibicc; 0003 the assembly of modus: the host build writes GNU assembly;
#   0004 the place of an error: it needs error_place_record of the system
#   files; 0005 the units of a program: it is the self-hosting entry of the
#   module.
{
  stdenv,
  fetchFromGitHub,
  makeWrapper,
  binutils-unwrapped,
}:
stdenv.mkDerivation {
  name = "chibicc-host";
  src = fetchFromGitHub {
    owner = "rui314";
    repo = "chibicc";
    rev = "90d1f7f199cc55b13c7fdb5839d1409806633fdb";
    hash = "sha256-sGSPQv9JPXTnyv+7CnmzWq1objCJRctK4wKII8GM26s=";
  };
  patches = map (name: ./patches + "/${name}") [
    "0002-reproducible-dates.patch"
    "0006-a-long-double-is-a-double.patch"
    "0007-static-assert.patch"
    "0008-include-guard-nesting.patch"
    "0009-class-of-an-argument.patch"
    "0010-result-of-a-large-struct.patch"
  ];
  nativeBuildInputs = [makeWrapper];
  dontConfigure = true;
  buildPhase = ''
    runHook preBuild
    make chibicc
    runHook postBuild
  '';
  # chibicc finds its include folder beside the path of its executable.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/bin
    cp chibicc $out/bin/
    cp -r include $out/bin/include
    # chibicc calls the assembler as; the wrapper keeps the path of the
    # executable as argv[0], so the include folder is still found beside it.
    wrapProgram $out/bin/chibicc --prefix PATH : ${binutils-unwrapped}/bin
    runHook postInstall
  '';
}
