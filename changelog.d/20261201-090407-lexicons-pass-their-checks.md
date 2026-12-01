type: Fixed

**The lexicons of the repository pass their checks.** `modustool lex lint` accepts `{}`, the pins of a lexicon with no input, and the lexicon of db_browser names the store rights `.Read` and `.Write` and no longer reads the catalog as an input, so each lexicon of `src/outside/lexicons` evaluates and loads, which a host test checks.
