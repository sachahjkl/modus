{
  name = "recipes",
  about = "The start of a builder (src/md/features/recipes.md, \"The builder\"): this service starts the module of the builder as a call host, gives it an input store that reads only and an empty store \"out\", both shares of places of its private store, and calls its export build with a bound",
  form = .Process,
  category = .Service,
  imports = ["cryptography"],
}
