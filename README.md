# Idunn

[![Version](https://img.shields.io/badge/dynamic/toml?url=https%3A%2F%2Fraw.githubusercontent.com%2Fsloppyman2567%2Fidunn%2Fmain%2FCargo.toml&query=%24.package.version&label=version&color=blue)](https://github.com/sloppyman2567/idunn/blob/main/Cargo.toml)

Experimental Rust-based Mach-O compatibility layer using FrostJIT as the ARM64 backend.

Run macOS ARM64 binaries on Linux.

Status: early work in progress. It runs small ARM64 Mach-O programs that use
`LC_MAIN`, together with their own dynamic libraries. A small libSystem of our
own covers the common parts of the C library, so simple command line programs
written in C run. Games that use SDL2 can open windows, play sound and read
input through your computer's own SDL2. The first one is the unmodified Mac
version of Chocolate Doom. A program that needs more, such as math functions,
threads or Objective-C, stops with the name of the missing function or library.
The guest gets its arguments and environment like a macOS program. `main` can return or call Darwin `exit`, and the guest can use Darwin
`read`, `write`, `open`, `close`, `dup`, `pipe`, `dup2`, `stat`, `fstat`,
`lseek`, `stat64`, `fstat64` and `unlink` on host files and the standard
streams. It can map memory and files with `mmap`, and use `munmap`,
`mprotect`, `madvise` and `msync` on them.

## Build and test

Clone with the FrostJIT submodule (`External/frostjit/`):

```sh
git clone --recurse-submodules https://github.com/sloppyman2567/idunn.git
cd idunn
```

Install `clang` and `lld` first: they build the guest's own libraries. Without them
the build prints a warning, and only programs that bring all their own
libraries run.

Build and test. Cargo calls `make` inside the submodule to build `libfrostjit.a`.

```sh
cargo test
cargo run -- --version
cargo run -- path/to/program [arguments...]
```

`--version` prints the Idunn version. The command returns the guest
program's exit code. The guest sees the file path as `argv[0]`, the words
after it as `argv[1..]`, and the host environment as its environment.

Idunn does not start a program that needs a missing library or function. Put
`--allow-missing` before the path to start it anyway. It then stops only if it
uses something that is missing:

```sh
cargo run --release -- --allow-missing path/to/chocolate-doom -iwad path/to/freedoom1.wad
```

Games need SDL2 on your computer. Most distributions call the package `sdl2`,
`libsdl2-2.0-0` or `sdl2-compat`.

The tests include real ARM64 Mach-O programs built with `clang` and `ld64.lld`.
They are skipped if either tool is not installed.

See [Docs/Architecture.md](Docs/Architecture.md) for the current layout and limits.
