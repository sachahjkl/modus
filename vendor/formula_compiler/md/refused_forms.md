# The refused forms

Each design file holds its own refused forms. This file holds the refusals that shape the whole project.

- **LLVM.** About 1.5 million lines of C++ for x86-64 alone, which the bootstrap of modus cannot build without a C++ compiler from the seed. Its order of work depends on addresses: the build of modus patches LLVM 18 for it, and LLVM 22.1.8 has two more faults of this kind (`src/md/infrastructure/llvm_of_the_build.md` of modus). Its speed of compile is about 20 to 50 times under the goal. LLVM stays the comparison of the speed of the code.
- **A C backend** (formula writes C, and a C compiler makes the code). The speed of the compile is then the speed of the C compiler. chibicc keeps each value on the stack and has no vector type, so the code of the chain is slow; with clang, LLVM is back. And it is a temporary form that a backend of our own replaces.
- **QBE as it is.** About 12,000 lines of C under the MIT license, the reference of this design for its SSA and its allocator. It has no vector types, no atomics, no `i128` and no volatile access, and modus uses all four (12, 139, 31 and 86 files). Vectors change its register classes. It writes text for an assembler of GNU. The bootstrap of modus keeps one measure open: a patch of QBE for the four, under 3,000 lines, whose output passes the machine tests, replaces the backend of formula. formula takes its ideas, not its code.
- **A garbage collector.** Pauses that a frame budget does not allow, memory that the program does not own, and a runtime that a module of modus does not want. Arenas cover the patterns of modus.
- **Exceptions.** A hidden path out of each call, tables of unwinding in each module, and a cost of each call site. Errors are values.
- **A second language for the build scripts.** The build program is formula ([features/metaprogramming.md](features/metaprogramming.md)).
- **A front end of Odin in C++ or a fork of the compiler of Odin.** 125,000 lines of C++ that the releases of Odin move away from, and they keep the context and the semantics of Odin.
