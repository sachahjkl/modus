// Its import is not in the boot image: a loader refuses it.
{
  name = "lonely",
  about = "A module of commands whose import is not in the boot image",
  form = .Callable,
  imports = ["test_callee"],
}
