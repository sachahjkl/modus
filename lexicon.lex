// The lexicon of modus. Its output catalog is one module recipe for each
// module that a module.lex describes, read from the tree of this source,
// and its output lexicons gives the lexicons of this repository over that
// catalog (src/md/features/module_descriptions.md, "One recipe for each
// module"; src/md/features/lexicon_inputs.md, "The catalog of modus is an
// output of the lexicon of modus").
let
  // A folder contributes a module only when it has a description.
  groups = [
    "src/modules/system",
    "src/modules/applications",
    "src/modules/libraries",
    "src/modules/demonstrations",
    "src/modules/tests"
  ],
  holds_a_description = (folder) => any(entries(subtree(here(), folder)), (file) => file = "module.lex"),
  folders = flat_map([
    ["src/modulus", "src/bootstrap/hex0"],
    flat_map(groups, (group) => map(entries(subtree(here(), group)), (name) => group + "/" + name))
  ], (list) => list)
    |> filter(holds_a_description),
  // A module.lex gives one description, or a list of them when one source
  // gives several modules.
  module_items = flat_map(folders, (folder) =>
    let value = import(folder + "/module.lex") in
    match value {
      { name, ... } => [{ folder = folder, description = value }],
      _ => map(value, (description) => { folder = folder, description = description }),
    }
  ),
  // A field that a description may leave out: its value in a list of one
  // when the description has it, and an empty list else.
  given = (description, field_name) =>
  filter([field_name], (name) => has(description, name)) |> map((name) => field(description, name)),
  listed = (description, field_name) => given(description, field_name) |> flat_map((names) => names),
  // Each import and each child is the entry module of the recipe of that
  // module, a first-level input; the outside source is the tree of its folder.
  module_recipe = (item, source, mode, modules) =>
  let description = item.description in
  let inputs = from_entries(flat_map([
    [
      { name = "compiler", value = subtree(here(), "vendor/formula_compiler") },
      { name = "standard_library", value = subtree(here(), "vendor/std") },
      { name = "trame", value = subtree(here(), "vendor/trame") },
      { name = "trame_vendor", value = subtree(here(), "vendor/trame_vendor") },
      { name = "module", value = source },
      { name = "library", value = subtree(here(), "src/library") },
      { name = "runtime", value = subtree(here(), "src/runtime") },
      { name = "tool", value = subtree(here(), "tools/modustool") },
      { name = "description", value = description },
      { name = "folder", value = item.folder },
      { name = "mode", value = mode },
    ],
    map(listed(description, "imports"), (name) => { name = "import_" + name, value = field(modules, name).module }),
    map(listed(description, "children"), (name) => { name = "child_" + name, value = field(modules, name).module }),
    map(given(description, "outside_source"), (name) => {
      name = "outside_source",
      value = subtree(here(), "src/outside/" + name)
    }),
  ], (list) => list)) in
  if mode = "release" && (item.folder = "src/modulus" || item.folder = "tools/modustool/machine/formula_builder" ||
      any(given(description, "outside_source"), (name) => name != "chibicc"))
  then recipe(module(blake3:879aec19b9dbe784ab409f77bb8f0d9bf5b89218b7f09c175aae466944d9a38a), inputs)
  else module_build(inputs),
  modules_for = (mode) =>
  let recipes = from_entries(map(module_items, (item) => {
    name = item.description.name,
    value = module_recipe(item, subtree(here(), item.folder), mode, recipes),
  })),
  in recipes,
  modules = modules_for("debug"),
  release_modules = modules_for("release"),
  images = import("images.lex"),
  image_for = (image, catalog_modules) =>
  {
    kernel = field(catalog_modules, image.kernel).module,
    modules = map(image.modules, (name) => [name, field(catalog_modules, name).module]),
    builder = if has(image, "builder") then image.builder else "",
    resources = image.resources,
  },
  desktop_image_for = (catalog_modules, builder, inputs) =>
  let image = images.desktop,
      paths = map(inputs, (item) => item.path),
      names = image.resources(paths),
      ordered = assert(len(paths) = len(unique(paths)) && len(paths) = len(names), "Supply each desktop resource once.",
        map(names, (path) => at(filter(inputs, (item) => item.path = path), 0))),
  in recipe(catalog_modules.image_builder.module, from_entries(flat_map([
    [
      { name = "kernel", value = field(catalog_modules, image.kernel).module },
      { name = "modules", value = image.modules ++ [image.builder] },
      { name = "resources", value = map(ordered, (item) => [item.input, item.path]) },
      { name = image.builder, value = builder },
    ],
    map(image.modules, (name) => { name = name, value = field(catalog_modules, name).module }),
    map(ordered, (item) => { name = item.input, value = item.bytes }),
  ], (list) => list))),
  boot_run_for = (catalog_modules) =>
  let image = images.boot_run in
  recipe(catalog_modules.image_builder.module, from_entries(flat_map([
    [
      { name = "kernel", value = field(catalog_modules, image.kernel).module },
      { name = "modules", value = image.modules },
      { name = "resources", value = image.resources },
    ],
    map(image.modules, (name) => { name = name, value = field(catalog_modules, name).module }),
  ], (list) => list))),
  trust_store_for = (catalog_modules) => recipe(catalog_modules.nss_builder.module, { source = file_tree(mozilla.bytes) }),
  mozilla = import("src/library/modus/trust_store/mozilla.lex"),
  // A lexicon of this repository takes modus from this tree: it cannot pin
  // the tree that holds its pin.
  repository_lexicon = (folder) => declaration(subtree(here(), folder)) with { inputs.modus = declaration(here()) },
in
lexicon {
  about         = "Provides a capability-based desktop environment, module catalog, and reproducible build recipes.",
  license       = "MIT",
  documentation = "README.md",
  changelog     = "CHANGELOG.md",
  home          = "https://modus.systems",
  issues        = "https://github.com/sachahjkl/modus/issues",
  subjects      = .Kernel | .Security | .Storage | .Graphics | .Network,
  keywords      = ["capability", "reproducible", "desktop"],
  source        = here(),
  inputs        = {
    formula_compiler = github("sachahjkl/formula", path = "src", commit = "13e71dd0505577bc57c738672fd2df6b854391db"),
    lexpkgs = github("sachahjkl/lexpkgs", branch = "main"),
    std = github("sachahjkl/formula", path = "library", commit = "13e71dd0505577bc57c738672fd2df6b854391db"),
    trame = github("sachahjkl/trame", path = "src", commit = "962aff95ad6618c7928ebc949f68aa6320bf4006"),
    trame_vendor = github("sachahjkl/trame", path = "vendor", commit = "962aff95ad6618c7928ebc949f68aa6320bf4006"),
  },
  outputs       = {
    catalog = described({
      images = images,
      console = image_for(images.console, modules),
      release_console = image_for(images.console, release_modules),
      desktop = image_for(images.desktop, modules),
      release_desktop = image_for(images.desktop, release_modules),
      installer = image_for(images.installer, modules),
      release_installer = image_for(images.installer, release_modules),
      browser_desktop = image_for(images.browser_desktop, modules),
      release_browser_desktop = image_for(images.browser_desktop, release_modules),
      browser_console = image_for(images.browser_console, modules),
      release_browser_console = image_for(images.browser_console, release_modules),
      boot_run = boot_run_for(modules),
      release_boot_run = boot_run_for(release_modules),
      desktop_image = (builder, inputs) => desktop_image_for(modules, builder, inputs),
      release_desktop_image = (builder, inputs) => desktop_image_for(release_modules, builder, inputs),
      modules = modules,
      release_modules = release_modules,
      release_formula_builder = module_recipe({
        description = { name = images.desktop.builder, form = .Callable, outside_source = "chibicc" },
        folder = "tools/modustool/machine/formula_builder",
      }, subtree(here(), "tools/modustool/machine/formula_builder"), "release", release_modules),
      mozilla = mozilla,
      trust_store = trust_store_for(modules),
      release_trust_store = trust_store_for(release_modules),
      formula = {
        module = (source, description) => module_recipe({
          folder = "src/modules/applications/" + description.name,
          description = description,
        }, source, "debug", modules),
      },
      c = {
        builder = modules.c_builder,
        compiler = modules.c_compiler,
        assembler = modules.assemble,
        // The source is an argument: here() in this text is the tree of
        // modus, not the tree of the lexicon that builds.
        module = (source, path) => recipe(modules.c_builder.module, {
          assembler = modules.assemble.module,
          compiler = modules.c_compiler.module,
          host = modules.host.module,
          path = path,
          source = source,
        }),
      },
    }, {
      about    = "Exposes the module recipes and builders of this release.",
      subjects = .Kernel | .Processes,
    }),
    lexicons = described({
      collatz = repository_lexicon("src/outside/lexicons/collatz"),
      db_browser = repository_lexicon("src/outside/lexicons/db_browser"),
      store_explorer = repository_lexicon("src/outside/lexicons/store_explorer"),
    }, {
      about    = "Collects the example application lexicons built over the catalog.",
      subjects = .Processes,
    }),
  },
}
