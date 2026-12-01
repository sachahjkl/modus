// The C builder module implementing modus:contract/builder: compiles a C
// source from a recipe's source tree into a validated module using
// c_compiler and assemble in zero-grant child call hosts.
{
  name = "c_builder",
  about = "Sandboxed C builder module implementing the modus:contract/builder contract (src/md/features/application_lexicons.md, \"The catalog of the system\"; src/md/features/recipes.md, \"The builder\")",
  form = .Callable,
  category = .Service,
}
