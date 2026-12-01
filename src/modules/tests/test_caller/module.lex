{
  name = "test_caller",
  about = "A test module that imports test_callee and has the entry",
  form = .Callable,
  imports = ["test_callee"],
  placement = .Host_Test,
}
