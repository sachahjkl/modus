# The Nix reader accepts only canonical GitHub git pins. Archive pins
# have no commit for fetchTree, even at a GitHub address.
# (src/md/infrastructure/host_pins.md, "How Nix reads `pins.lex`").
#
# It reads the one canonical form that modustool pins update and formula vendor
# write, line by line, and throws on any other line: it is not a parser of Lex.
# modustool pins check proves that the one evaluator of Lex reads the same pins
# from a file in this form.
#
# The fetch is an argument so that the check of the flake reads fixtures
# with no network (pins_reader_check.nix). builtins.fetchTree, and not
# builtins.fetchGit: fetchGit applies export-ignore since Nix 2.20, so its
# tree is not the tree of the commit; nix flake prefetch, which gives the
# hash of the pin, fetches as fetchTree does.
#
# Pins with nix_archive_hash are fetched through `fetch` and carry `modusTree`.
# Vendored pins without nix_archive_hash (such as `std` in `vendor/std`) are
# returned as metadata records without calling `fetch`.
{fetch ? builtins.fetchTree}: pinsFile: let
  inherit (builtins) all deepSeq elem elemAt filter isString length listToAttrs match readFile seq split toString;

  text = readFile pinsFile;
  lines = filter isString (split "\n" text);
  count = length lines;

  zeroHash = "blake3:0000000000000000000000000000000000000000000000000000000000000000";
  lexKeywords = ["let" "in" "with" "if" "then" "else" "true" "false" "match"];

  refuse = number: expected:
    throw "pins.lex, line ${toString number}: the line is not in the canonical form of the lock (expected ${expected}). Run modustool pins update to write it again.";

  lineMatch = index: pattern: expected: let
    groups = match pattern (elemAt lines index);
  in
    if groups == null
    then refuse (index + 1) expected
    else groups;

  # The addresses that the tool keeps: a repository of GitHub, an owner and
  # a name of letters, digits, '.', '-' and '_'.
  githubAddress = "\"(https://github\\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+)\"";
  literalText = "\"([^\"\\\\$\r\t]+)\"";

  pathIsValid = value:
    match "/.*" value
    == null
    && match ".*/" value == null
    && match ".*//.*" value == null
    && value != ".."
    && match "\\.\\./.*" value == null
    && match ".*/\\.\\." value == null
    && match ".*/\\.\\./.*" value == null;

  parseFieldValue = lineNum: fieldName: rawValue:
    if fieldName == "address"
    then let
      m = match githubAddress rawValue;
    in
      if m == null
      then refuse lineNum "    address = \"https://github.com/<owner>/<repo>\","
      else elemAt m 0
    else if elem fieldName ["branch" "tag" "version"]
    then let
      m = match literalText rawValue;
    in
      if m == null || builtins.stringLength (elemAt m 0) > 128
      then refuse lineNum "a literal ${fieldName} of 1 to 128 bytes"
      else elemAt m 0
    else if fieldName == "commit"
    then let
      m = match "\"([0-9a-f]{40})\"" rawValue;
    in
      if m == null
      then refuse lineNum "    commit = \"<40 lower case hex digits>\","
      else elemAt m 0
    else if fieldName == "nix_archive_hash"
    then let
      m = match "\"(sha256-[A-Za-z0-9+/]{43}=)\"" rawValue;
    in
      if m == null
      then refuse lineNum "    nix_archive_hash = \"sha256-<43 base64 chars>=\","
      else elemAt m 0
    else if fieldName == "path"
    then let
      m = match literalText rawValue;
    in
      if m == null || !(pathIsValid (elemAt m 0))
      then refuse lineNum "    path = \"<relative folder path>\","
      else elemAt m 0
    else if fieldName == "signature"
    then let
      m = match "(blake3:[0-9a-f]{64})" rawValue;
    in
      if m == null || elemAt m 0 == zeroHash
      then refuse lineNum "    signature = blake3:<64 lower case hex digits>,"
      else elemAt m 0
    else if fieldName == "tree"
    then let
      m = match "(blake3:[0-9a-f]{64})" rawValue;
    in
      if m == null || elemAt m 0 == zeroHash
      then refuse lineNum "    tree = blake3:<64 lower case hex digits>,"
      else elemAt m 0
    else refuse lineNum "a canonical pin field (unknown field `${fieldName}`)";

  end = count - 2;

  parseFields = pinName: index: lastField: fields:
    if index >= end
    then refuse (index + 1) "  },"
    else let
      line = elemAt lines index;
    in
      if match "  [}]," line != null
      then
        if !(fields ? address)
        then throw "pins.lex: pin `${pinName}` is missing required field `address`."
        else if !(fields ? commit)
        then throw "pins.lex: pin `${pinName}` is missing required field `commit`."
        else if !(fields ? tree)
        then throw "pins.lex: pin `${pinName}` is missing required field `tree`."
        else if length (filter (name: builtins.hasAttr name fields) ["branch" "tag" "version"]) > 1
        then throw "pins.lex: pin `${pinName}` can have at most one of branch, tag and version."
        else {
          pin = {name = pinName;} // fields;
          next = index + 1;
        }
      else let
        parts = match "    ([a-z_]+) = (.+)," line;
      in
        if parts == null
        then refuse (index + 1) "    <field> = <value>,"
        else let
          fieldName = elemAt parts 0;
          rawValue = elemAt parts 1;
          value = parseFieldValue (index + 1) fieldName rawValue;
          orderCheck =
            if lastField == null
            then true
            else if fieldName == lastField
            then refuse (index + 1) "no duplicate field `${fieldName}`"
            else if lastField < fieldName
            then true
            else refuse (index + 1) "fields in alphabetical byte order (`${fieldName}` after `${lastField}`)";
        in
          seq orderCheck (
            seq value (
              parseFields pinName (index + 1) fieldName (fields // {${fieldName} = value;})
            )
          );

  parsePins = index: acc:
    if index == end
    then acc
    else let
      header = lineMatch index "  ([a-z][a-z0-9_]*) = [{]" "  <name> = {";
      pinName = elemAt header 0;
      nameCheck =
        if elem pinName lexKeywords
        then refuse (index + 1) "a pin name that is not a Lex keyword (`${pinName}`)"
        else true;
      parsed = seq nameCheck (parseFields pinName (index + 1) null {});
      pin = deepSeq parsed.pin parsed.pin;
    in
      seq pin (parsePins parsed.next (acc ++ [pin]));

  shape =
    if count < 3
    then throw "pins.lex: the file is not in the canonical form of the lock (a { line, pin blocks, a } line). Run modustool pins update to write it again."
    else if elemAt lines (count - 1) != ""
    then refuse count "a newline at the end"
    else if count == 3
    then throw "pins.lex: the file is not in the canonical form of the lock (a lock with no pin is {} on one line). Run modustool pins update to write it again."
    else seq (lineMatch 0 "[{]" "{") (lineMatch end "[}]" "}");

  pins = seq shape (parsePins 1 []);
  pinCount = length pins;
  sorted = builtins.genList (position: position == 0 || (elemAt pins (position - 1)).name < (elemAt pins position).name) pinCount;

  pinValue = pin:
    if pin ? nix_archive_hash
    then
      fetch {
        type = "git";
        url = pin.address;
        rev = pin.commit;
        narHash = pin.nix_archive_hash;
        shallow = true;
      }
      // {modusTree = pin.tree;}
    else
      {
        inherit (pin) address commit;
        modusTree = pin.tree;
      }
      // (
        if pin ? path
        then {inherit (pin) path;}
        else {}
      )
      // (
        if pin ? branch
        then {inherit (pin) branch;}
        else {}
      )
      // (
        if pin ? tag
        then {inherit (pin) tag;}
        else {}
      )
      // (
        if pin ? version
        then {inherit (pin) version;}
        else {}
      )
      // (
        if pin ? signature
        then {inherit (pin) signature;}
        else {}
      );
in
  # The canonical form of a lock with no pin is {} on one line.
  if text == "{}\n"
  then {}
  else
    seq shape (
      if all (x: x) sorted
      then
        listToAttrs (map (pin: {
            inherit (pin) name;
            value = pinValue pin;
          })
          pins)
      else throw "pins.lex: the pins are not in the byte order of their names. Run modustool pins update to write it again."
    )
