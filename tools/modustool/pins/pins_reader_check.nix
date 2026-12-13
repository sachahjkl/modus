# The check of the reader of pins.lex for Nix, with no network: a stub
# fetch, the pins.lex of the repository, a lock of two pins whose names and
# commits the check knows, vendored pins without nix_archive_hash, optional
# canonical fields, and each form that the reader must refuse.
{
  pkgs,
  pinsFile,
}: let
  inherit (builtins) attrNames concatStringsSep elemAt filter length map toFile tryEval;

  stubFetch = locked: {
    outPath = "/nix/store/00000000000000000000000000000000-stub";
    inherit (locked) url rev narHash;
  };
  forbidFetch = _: throw "fetch must not be called for a vendored pin without nix_archive_hash";
  read = file: import ./pins_reader.nix {fetch = stubFetch;} file;
  readText = text: read (toFile "pins.lex" text);
  readVendoredText = text: import ./pins_reader.nix {fetch = forbidFetch;} (toFile "pins.lex" text);
  refused = text: !(tryEval (attrNames (readText text))).success;

  hash = "sha256-S1mPcqLfIfIt9BteUTsDSpAUl/Vhar+OeA3GV2lEFb4=";
  tree = "ccc289b3428ed59e4ab91fb5c9fee5224f4cfdf4ec4a0bb3487a07d0fb2b8964";
  zeroTree = "0000000000000000000000000000000000000000000000000000000000000000";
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
  vendoredStd = [
    "  std = {"
    "    address = \"https://github.com/sachahjkl/formula\","
    "    commit = \"${commitB}\","
    "    path = \"library\","
    "    tree = blake3:${tree},"
    "  },"
  ];
  tagged = tag:
    lock [
      (elemAt vendoredStd 0)
      (elemAt vendoredStd 1)
      (elemAt vendoredStd 2)
      "    tag = \"${tag}\","
      (elemAt vendoredStd 4)
      (elemAt vendoredStd 5)
    ];
  longestTag = concatStringsSep "" (builtins.genList (_: "v") 128);
  optionalPin = [
    "  full = {"
    "    address = \"https://github.com/sachahjkl/formula\","
    "    branch = \"master\","
    "    commit = \"${commitA}\","
    "    nix_archive_hash = \"${hash}\","
    "    path = \"library\","
    "    signature = blake3:${tree},"
    "    tree = blake3:${tree},"
    "  },"
  ];
  lock = pins: lines (["{"] ++ pins ++ ["}"]);
  alpha = pinLines "alpha" "https://github.com/a/alpha" commitA;
  zeta = pinLines "zeta" "https://github.com/a/zeta" commitB;
  good = lock (alpha ++ zeta);
  goodRead = readText good;
  vendoredRead = readVendoredText (lock vendoredStd);
  mixedRead = readText (lock (alpha ++ vendoredStd));
  fullRead = readText (lock optionalPin);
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
      name = "a vendored pin without nix_archive_hash reads without calling fetch";
      ok =
        attrNames vendoredRead
        == ["std"]
        && vendoredRead.std.address == "https://github.com/sachahjkl/formula"
        && vendoredRead.std.commit == commitB
        && vendoredRead.std.path == "library"
        && vendoredRead.std.modusTree == "blake3:${tree}";
    }
    {
      name = "a lock mixing fetched and vendored pins reads both";
      ok =
        attrNames mixedRead
        == ["alpha" "std"]
        && mixedRead.alpha.rev == commitA
        && mixedRead.std.commit == commitB
        && mixedRead.std.path == "library";
    }
    {
      name = "a pin with optional fields reads";
      ok = attrNames fullRead == ["full"] && fullRead.full.rev == commitA && fullRead.full.modusTree == "blake3:${tree}";
    }
    {
      name = "a vendored pin keeps its exact tag";
      ok = (readVendoredText (tagged longestTag)).std.tag == longestTag;
    }
    {
      name = "empty, nonliteral and oversized tags are refused";
      ok = refused (tagged "") && refused (tagged "v$") && refused (tagged (longestTag + "x"));
    }
    {
      name = "a tag cannot accompany a branch or version";
      ok =
        refused (builtins.replaceStrings ["    tree ="] ["    tag = \"v1\",\n    tree ="] (lock optionalPin))
        && refused (builtins.replaceStrings ["  },"] ["    version = \"1\",\n  },"] (tagged "v1"));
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
      name = "path before commit is refused";
      ok = refused (lock [
        "  std = {"
        "    address = \"https://github.com/sachahjkl/formula\","
        "    path = \"library\","
        "    commit = \"${commitA}\","
        "    tree = blake3:${tree},"
        "  },"
      ]);
    }
    {
      name = "duplicate field is refused";
      ok = refused (lock [
        "  std = {"
        "    address = \"https://github.com/sachahjkl/formula\","
        "    commit = \"${commitA}\","
        "    path = \"library\","
        "    path = \"library\","
        "    tree = blake3:${tree},"
        "  },"
      ]);
    }
    {
      name = "unknown field is refused";
      ok = refused (lock [
        "  std = {"
        "    address = \"https://github.com/sachahjkl/formula\","
        "    commit = \"${commitA}\","
        "    extra = \"bad\","
        "    tree = blake3:${tree},"
        "  },"
      ]);
    }
    {
      name = "missing required commit field is refused";
      ok = refused (lock [
        "  std = {"
        "    address = \"https://github.com/sachahjkl/formula\","
        "    tree = blake3:${tree},"
        "  },"
      ]);
    }
    {
      name = "an archive pin at a GitHub address is refused";
      ok = refused (lock [
        "  std = {"
        "    address = \"https://github.com/sachahjkl/formula\","
        "    bytes = blake3:${tree},"
        "    tree = blake3:${tree},"
        "  },"
      ]);
    }
    {
      name = "missing required tree field is refused";
      ok = refused (lock [
        "  std = {"
        "    address = \"https://github.com/sachahjkl/formula\","
        "    commit = \"${commitA}\","
        "  },"
      ]);
    }
    {
      name = "zero tree hash is refused";
      ok = refused (lock [
        "  std = {"
        "    address = \"https://github.com/sachahjkl/formula\","
        "    commit = \"${commitA}\","
        "    tree = blake3:${zeroTree},"
        "  },"
      ]);
    }
    {
      name = "invalid paths are refused";
      ok =
        refused (lock [
          "  std = {"
          "    address = \"https://github.com/sachahjkl/formula\","
          "    commit = \"${commitA}\","
          "    path = \"/library\","
          "    tree = blake3:${tree},"
          "  },"
        ])
        && refused (lock [
          "  std = {"
          "    address = \"https://github.com/sachahjkl/formula\","
          "    commit = \"${commitA}\","
          "    path = \"a/../b\","
          "    tree = blake3:${tree},"
          "  },"
        ])
        && refused (lock [
          "  std = {"
          "    address = \"https://github.com/sachahjkl/formula\","
          "    commit = \"${commitA}\","
          "    path = \"library/\","
          "    tree = blake3:${tree},"
          "  },"
        ]);
    }
    {
      name = "Lex keyword pin name is refused";
      ok = refused (lock (pinLines "let" "https://github.com/a/let" commitA));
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
