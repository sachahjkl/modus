# The check of the reader of pins.lex for Nix, with no network: a stub
# fetch, the pins.lex of the repository, a lock of two pins whose names and
# commits the check knows, and each form that the reader must refuse.
{
  pkgs,
  pinsFile,
}: let
  inherit (builtins) attrNames concatStringsSep elemAt filter length map toFile tryEval;

  stubFetch = locked: {
    outPath = "/nix/store/00000000000000000000000000000000-stub";
    inherit (locked) url rev narHash;
  };
  read = file: import ./pins_reader.nix {fetch = stubFetch;} file;
  readText = text: read (toFile "pins.lex" text);
  refused = text: !(tryEval (attrNames (readText text))).success;

  hash = "sha256-S1mPcqLfIfIt9BteUTsDSpAUl/Vhar+OeA3GV2lEFb4=";
  tree = "ccc289b3428ed59e4ab91fb5c9fee5224f4cfdf4ec4a0bb3487a07d0fb2b8964";
  commitA = "1111111111111111111111111111111111111111";
  commitB = "2222222222222222222222222222222222222222";
  lines = list: concatStringsSep "" (map (line: line + "\n") list);
  pinLines = name: address: commit: [
    "  ${name} = {"
    "    address = \"${address}\","
    "    commit = \"${commit}\","
    "    nix_archive_hash = \"${hash}\","
    "    tree = blake3:${tree},"
    "  },"
  ];
  lock = pins: lines (["{"] ++ pins ++ ["}"]);
  alpha = pinLines "alpha" "https://github.com/a/alpha" commitA;
  zeta = pinLines "zeta" "https://github.com/a/zeta" commitB;
  good = lock (alpha ++ zeta);
  goodRead = readText good;
  repository = read pinsFile;

  cases = [
    {
      name = "the pins.lex of the repository reads";
      ok = (tryEval (attrNames repository)).success && attrNames repository != [];
    }
    {
      name = "a lock of two pins gives their names and commits";
      ok = attrNames goodRead == ["alpha" "zeta"] && goodRead.alpha.rev == commitA && goodRead.zeta.rev == commitB && goodRead.alpha.modusTree == "blake3:${tree}";
    }
    {
      name = "an empty lock reads";
      ok = attrNames (readText "{}\n") == [];
    }
    {
      name = "an empty lock on two lines is refused";
      ok = refused "{\n}\n";
    }
    {
      name = "an empty lock with no final newline is refused";
      ok = refused "{}";
    }
    {
      name = "CR line endings are refused";
      ok = refused (concatStringsSep "\r\n" (pkgs.lib.splitString "\n" good));
    }
    {
      name = "a missing final newline is refused";
      ok = refused (pkgs.lib.removeSuffix "\n" good);
    }
    {
      name = "swapped fields are refused";
      ok = refused (lock [(elemAt alpha 0) (elemAt alpha 2) (elemAt alpha 1) (elemAt alpha 3) (elemAt alpha 4) (elemAt alpha 5)]);
    }
    {
      name = "unsorted names are refused";
      ok = refused (lock (zeta ++ alpha));
    }
    {
      name = "duplicate names are refused";
      ok = refused (lock (alpha ++ alpha));
    }
    {
      name = "an address that is not GitHub is refused";
      ok = refused (lock (pinLines "alpha" "file:///etc" commitA));
    }
    {
      name = "a commit of 39 digits is refused";
      ok = refused (lock (pinLines "alpha" "https://github.com/a/alpha" "111111111111111111111111111111111111111"));
    }
  ];
  failed = filter (case: !case.ok) cases;
in
  if failed != []
  then throw "pins reader check: ${concatStringsSep "; " (map (case: case.name) failed)}"
  else
    pkgs.runCommand "pins-reader-check" {} ''
      echo "${toString (length cases)} cases of the reader of pins.lex passed" > $out
    ''
