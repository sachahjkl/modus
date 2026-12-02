# Clean layering of `src/library`

`src/library` holds four compiler-enforced source libraries instead of two: `modus` (contracts and the public app SDK), `lex` (the self-contained extractable Lex language subsystem), `driver` (hardware, boot, hypervisor, and privileged system support), and `internal` (single-module internal parts). Together with `modulus` (`src/modulus`, pure kernel parts), these collections form a strict acyclic dependency graph that both the Odin compiler and `modustool check static` enforce.

This design extends [repository_layout.md](repository_layout.md) and keeps the SDK layout of [sdk.md](sdk.md) exact: the SDK ships `src/library/modus` whole with zero filtering, and hardware drivers, privileged service plumbing, and extractable subsystems no longer live inside the public app SDK.

## Purpose

- **Keep the public app SDK clean.** Applications, demonstrations, library modules, and outside modules compile against `modus:` only for OS services, UI, graphics, text, cryptography, and networking. Hardware drivers (`pci`, `virtio`, `tpm2`, `bochs_display`, `bootscreen`, `guest_regions`) and privileged system plumbing (`principals`, `keyboard_layout`, `screen_presence`, `storage_port`) cannot leak into `modus:` or into the SDK.
- **Make extractable subsystems self-contained.** `src/library/lex` (`lex:`) holds the Lex scanner, condition checker, parser, evaluator, and formatting tools with zero dependency on `modus:system`, `modus:display`, `modus:graphics`, `modus:terminal`, `driver:`, or `internal:`. Moving Lex to its own repository becomes a direct move with no untangling.
- **Enforce borders twice.** The compiler omits collection flags that a target cannot use, and `tools/modustool/build/library_imports_check.odin` checks every source and test in `src` so a language server or host test cannot bypass the boundary.

## The layer hierarchy

| Layer | Folder | Collection flag | Allowed imports | Ships in SDK |
|---|---|---|---|---|
| 0. Contracts | `src/library/modus/contract/<pkg>` | `-collection:modus=src/library/modus` | `base:`, `modus:contract/*` | Yes |
| 1. Public App SDK | `src/library/modus/<pkg>` | `-collection:modus=src/library/modus` | `base:`, `modus:contract/*`, `modus:*` | Yes |
| 2a. Extractable Lex | `src/library/lex/<pkg>` | `-collection:lex=src/library/lex` | `base:`, `modus:contract/*`, `lex:*`, pure utilities (`modus:hash_table`, `modus:fast_hash`, `modus:sentence`) | No |
| 2b. Driver and platform support | `src/library/driver/<pkg>` | `-collection:driver=src/library/driver` | `base:`, `modus:contract/*`, `modus:*`, `driver:*` | No |
| 3. Internal parts | `src/library/internal/<owner>/<part>` | `-collection:internal=src/library/internal` | `base:`, `modus:contract/*`, `modus:*`, `lex:*`, `internal:<same-owner>/*`; `driver:*` only when `<owner>` is `boot_program` or a module of `system` or `tests` | No |
| Kernel and kernel parts | `src/modulus` | `-collection:modulus=src/modulus` | `base:`, `modus:contract/*`, `modulus:<part>` | No |

### Module groups and outside modules

- **Outside modules** (`modustool module-build` and SDK builds) receive `-collection:modus=<sdk>/library/modus` only. The compiler refuses `lex:`, `driver:`, `internal:`, and `modulus:`.
- **`src/modules/applications`**, **`src/modules/demonstrations`**, and **`src/modules/libraries`** never receive `-collection:driver` and `library_imports_check.odin` refuses `driver:` in them and in their internal parts.
- **`src/modules/applications`** receives `modus:`, `lex:`, and `internal:` (for `assistant` and any future Lex-aware app). **`src/modules/demonstrations`** and **`src/modules/libraries`** receive `modus:` and `internal:` only.
- **`src/modules/system`** and **`src/modules/tests`** receive `modus:`, `driver:`, `lex:`, and `internal:`.
- **`src/boot`** receives `modus:`, `driver:`, and `internal:`.
- **`tools/modustool`** receives all system collections plus `modustool:`.

### Package placement

- **`src/library/driver` (`driver:`)**: `bochs_display`, `bootscreen` (with `image_card`), `guest_regions`, `keyboard_layout`, `pci`, `principals`, `screen_presence`, `storage_port`, `tpm2`, `virtio`.
- **`src/library/lex` (`lex:`)**: `console_language`, `console_condition`, `lex_parser`, `lex_evaluator`, `lex_tools`.
- **`src/library/modus/contract/code_runs`**: holds the wire contract types `Code_Kind`, `Code_Run`, `Code_Runs`, `Edit_Code_Runs`, and their pure validators, extracted from `src/library/modus/terminal` so `lex:console_language` does not pull `modus:terminal`, `modus:display`, `modus:graphics`, or `modus:system` into Lex.
- **`src/library/modus` (`modus:`)**: `src/library/modus/contract` plus the public app SDK packages (`system`, `storage`, `display`, `graphics`, `interface`, `network`, `tcp`, `quic`, `quic_server`, `web`, `tls_tcp`, `ssh_client`, `terminal`, `text_rendering`, `text_model`, `vector_font`, `layout`, `random`, `calendar`, `cryptography`, `cryptography_primitives`, `sentence`, `hash_table`, `fast_hash`, `line_editor`, `console_results`, `ast_codebase`, `disk_process`, `kept_choices`, `key_path`, `kind_icons`, `mark`, `instruction_sets`, `lockers`, `relay`, `trigonometry`, `twins`).

## Owner rules

The owner rule of `tools/modustool/build/library_imports_check.odin` covers all four libraries under `src/library`:

- A package of `modus:` outside `src/library/modus/contract`, a package of `driver:`, and a package of `lex:` must have at least two owning bodies of code (or one owner in `src/modules/libraries` for `modus:`).
- An internal part in `internal:<owner>/<part>` must have `<owner>` as its one owner.

## SDK boundary

`tools/modustool/build/sdk.odin` packs only `src/library/modus` into `<sdk>/library/modus`. Both `sdk-pack` and `sdk-verify` refuse any path segment named `internal`, `modulus`, `driver`, or `lex`.

## Refused forms

- **Re-export shims under `modus:` for moved packages.** Call sites import `driver:*` and `lex:*` directly. Keeping aliases inside `modus:` breaks the compiler boundary and leaves dead forwarding files in the SDK.
- **Subfolders inside `src/library/modus` (`modus:driver/*`, `modus:lex/*`).** Anything inside `src/library/modus` ships in the SDK and remains visible under `-collection:modus`. Separate source libraries under `src/library` give a compiler-enforced boundary with zero file filtering during SDK assembly.
- **Letting `lex:` depend on `modus:terminal` or `modus:line_editor`.** `lex:console_language` only needs the wire types of `modus:contract/code_runs`, and `lex:lex_parser` and `lex:console_condition` own their line-length bounds directly instead of importing a UI editor package.
- **Letting `driver:` or `modus:` import `lex:`.** The dependency graph stays strictly acyclic: `contract` <- `modus` <- (`driver`, `lex`) <- `internal` and modules.

## State

Built.
