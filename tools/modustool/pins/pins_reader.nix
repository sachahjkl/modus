# The reader of the canonical form of pins.lex for Nix
# (src/md/infrastructure/host_pins.md, "How Nix reads the lock").
#
# It reads the one form that modustool pins update writes, line by line,
# and throws on any other line: it is not a parser of Lex. modustool pins
# check proves that the one evaluator of Lex reads the same pins from a
# file in this form.
#
# The fetch is an argument so that the check of the flake reads fixtures
# with no network (pins_reader_check.nix). builtins.fetchTree, and not
# builtins.fetchGit: fetchGit applies export-ignore since Nix 2.20, so its
# tree is not the tree of the commit; nix flake prefetch, which gives the
# hash of the pin, fetches as fetchTree does.
{fetch ? builtins.fetchTree}: pinsFile: let
  inherit (builtins) elemAt filter genList isString length listToAttrs match readFile split toString;

  text = readFile pinsFile;
  lines = filter isString (split "\n" text);
  count = length lines;

  refuse = number: expected:
    throw "pins.lex, line ${toString number}: the line is not in the canonical form of the lock (expected ${expected}). Run modustool pins update to write it again.";

  # The groups of a line that matches its pattern, or a refusal that names
  # the line from 1.
  lineMatch = index: pattern: expected: let
    groups = match pattern (elemAt lines index);
  in
    if groups == null
    then refuse (index + 1) expected
    else groups;

  # The addresses that the tool keeps: a repository of GitHub, an owner and
  # a name of letters, digits, '.', '-' and '_'.
  githubAddress = "\"(https://github\\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+)\"";

  # The lines of one pin: its name, its four fields in the byte order of
  # their names, and its end.
  linesOfPin = 6;
  pinAt = position: let
    first = 1 + position * linesOfPin;
    field = offset: name: value: elemAt (lineMatch (first + offset) "    ${name} = ${value}," "    ${name} = <value>,") 0;
    name = elemAt (lineMatch first "  ([a-z][a-z0-9_]*) = [{]" "  <name> = {") 0;
    pin = {
      inherit name;
      address = field 1 "address" githubAddress;
      commit = field 2 "commit" "\"([0-9a-f]{40})\"";
      nixArchiveHash = field 3 "nix_archive_hash" "\"(sha256-[A-Za-z0-9+/]{43}=)\"";
      tree = field 4 "tree" "(blake3:[0-9a-f]{64})";
    };
  in
    # Each line is checked before any pin is given, whichever field a
    # reader asks for.
    builtins.seq (lineMatch (first + 5) "  [}]," "  },") (builtins.deepSeq pin pin);

  # The text ends with a newline, so the last item of the split is empty.
  pinCount = (count - 3) / linesOfPin;
  shape =
    if count < 3 || (count - 3) - pinCount * linesOfPin != 0
    then throw "pins.lex: the file is not in the canonical form of the lock (a { line, blocks of 6 lines, a } line). Run modustool pins update to write it again."
    else if pinCount == 0
    then throw "pins.lex: the file is not in the canonical form of the lock (a lock with no pin is {} on one line). Run modustool pins update to write it again."
    else if elemAt lines (count - 1) != ""
    then refuse count "a newline at the end"
    else builtins.seq (lineMatch 0 "[{]" "{") (lineMatch (count - 2) "[}]" "}");

  pins = genList pinAt pinCount;
  sorted = genList (position: position == 0 || (elemAt pins (position - 1)).name < (elemAt pins position).name) pinCount;

  fetchPin = pin:
    fetch {
      type = "git";
      url = pin.address;
      rev = pin.commit;
      narHash = pin.nixArchiveHash;
      shallow = true;
    }
    // {modusTree = pin.tree;};
in
  # The canonical form of a lock with no pin is {} on one line.
  if text == "{}\n"
  then {}
  else
    builtins.seq shape (
      if builtins.all (x: x) sorted
      then
        listToAttrs (map (pin: {
            inherit (pin) name;
            value = fetchPin pin;
          })
          pins)
      else throw "pins.lex: the pins are not in the byte order of their names. Run modustool pins update to write it again."
    )
