type: Fixed

**Web Console and Web Desktop WebAssembly kernel.** Ported `modustool browser-machine` (`build`, `console`, `boot`, `console-boot`) to pure Formula using Formula's `wasm64p32` target, added `CMPSB` (`0xA6`) to `software_machine`, restored `modulus_kernel.wasm` and `console.image` publishing in `.github/workflows/site.yml`, streamed live COM1 boot output into `/console/` and `/desktop/`, and tightened kernel boot log wording.
