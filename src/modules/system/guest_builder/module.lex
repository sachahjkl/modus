// The sandboxed guest builder: runs a deterministic, zero-network guest
// with a read-only input disk and a blank writable output disk
// (src/md/features/recipes.md).
{
  name = "guest_builder",
  about = "Sandboxed freestanding guest builder module (src/md/features/recipes.md, \"The three kinds of builder\"; src/md/features/foreign_systems.md, \"The machine of a Linux guest\")",
  form = .Callable,
  category = .Service,
}
