// It compares the package compiled in with the two modules, so it has
// no setting: its window layer is its own code.
{
  name = "interface_through_module",
  about = "The interface package as a module, for one process: one frame built in two ways, compared",
  form = .Process,
  imports = ["interface_module", "drawing", "text_rendering"],
}
