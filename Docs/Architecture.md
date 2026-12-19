# Architecture

Machcompat is an experiment in running macOS ARM64 programs on x86_64 Linux.

The first slice is a small Rust runner. It parses a 64-bit ARM64 Mach-O
executable, maps its segments into a FrostJIT CPU, and starts at the `LC_MAIN`
entry point. The only Darwin system call it handles is `exit` (number 1),
called with `svc #0x80`. Like dyld, it treats a return from `main` as a call
to `exit` with the returned value: the link register points at a small exit
trampoline page mapped at `0x7f_0000_0000`.

## Startup

Like dyld's `LC_MAIN` path, the runner calls the entry point with `argc` in
x0, `argv` in x1, `envp` in x2, and the `apple` vector in x3. The stack
holds the same block the kernel gives dyld: the string area at the top,
then, below it, the `argc` word, the `argv` pointers, a NULL, the `envp`
pointers, a NULL, the `apple` pointers, and a NULL. `sp` points at the
`argc` word and is 16-byte aligned. The kernel also puts a word for the
main Mach-O header below `argc`; dyld drops it before `main`, so it is not
written here.

The `apple` vector holds only the executable path (`argv[0]`). The kernel
and dyld add more platform strings there for libc; nothing in this layer
reads them.

## Layout

- `Source/` holds the Rust library and the `machcompat` command.
- `Tests/` holds integration tests and a small Mach-O fixture builder.
- `Fixtures/` holds source for real Mach-O test programs built with
  `clang` and `ld64.lld`.
- `Tools/Build.rs` builds `libfrostjit.a` from the submodule and links it.
  It always uses FrostJIT's release profile and ignores an exported
  `CXXFLAGS`, which would replace the flags FrostJIT's Makefile needs.
- `External/frostjit/` is the FrostJIT submodule. The build uses its
  standalone CPU library and the C API in `Include/FrostJIT/frost_cpu.h`.
- `Docs/` holds design notes.

Top-level folder names use TitleCase.

## Current limits

- Only `MH_EXECUTE` files with ARM64 code and an `LC_MAIN` command run.
- Static executables from `ld64.lld` run when they have no dylibs or fixups.
  `LC_LOAD_DYLINKER` and `LC_DYLD_INFO` with zero bind, rebase, weak-bind,
  and lazy-bind sizes are accepted.
- Dynamic binaries that need dyld, chained fixups, dylibs, or nonzero
  bind/rebase fixups are rejected.
- Segments whose file size is larger than their memory size are rejected,
  using the same rule as dyld.
- Only the `exit` Darwin system call is handled.
- The guest gets the file path as `argv[0]` and the host environment as
  `envp`. The `apple` vector has only the executable path.
- One guest runs at a time in a process. FrostJIT reserves up to 64 TiB of
  host address space per CPU, so a parallel run waits for the running guest.
- `LC_UNIXTHREAD` entry points are rejected; only `LC_MAIN` runs.
- x86_64 code, fat binaries, and 32-bit Mach-O files are not supported.
