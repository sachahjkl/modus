// The C compiler: chibicc, ported. The console calls it in a call
// host, and gives its text to assemble (src/md/features/c_compiler.md).
{
  name = "c_compiler",
  about = "The C compiler as a module: chibicc, ported",
  form = .Callable,
  category = .Service,
  outside_source = "chibicc",
}
