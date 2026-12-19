# Architecture

Machcompat is an experiment in running macOS ARM64 programs on x86_64 Linux.

The first slice is a small Rust runner. It parses a 64-bit ARM64 Mach-O
executable, maps its segments into a FrostJIT CPU, and starts at the `LC_MAIN`
entry point. Darwin system calls are called with `svc #0x80` and the number
in x16. It handles `exit` (1), `read` (3), `write` (4), `open` (5),
`close` (6), `unlink` (10), `dup` (41), `dup2` (90) and `lseek` (199).
Like dyld, it treats a return from `main` as a call to `exit`
with the returned value: the link register points at a small exit trampoline
page mapped at `0x7f_0000_0000`.

## Startup

Like dyld's `LC_MAIN` path, the runner calls the entry point with `argc` in
x0, `argv` in x1, `envp` in x2, and the `apple` vector in x3. The stack
holds the same block the kernel gives dyld: the string area at the top,
then, below it, the `argc` word, the `argv` pointers, a NULL, the `envp`
pointers, a NULL, the `apple` pointers, and a NULL. `sp` points at the
`argc` word and is 16-byte aligned. The kernel block also has a pointer to
the main Mach-O header below `argc`. dyld4 reads that as the first field of
its `KernelArgs` and calls `main` from a C stack frame, so `sp` at `main`
has a different value on macOS. This runner does not make that frame; C
programs get their arguments from x0..x3 and do not read `sp`.

The `apple` vector holds one string, `executable_path=<path>`, as xnu's
`exec_save_path` stores it first. This layer has no separate exec path, so
it uses `argv[0]`. macOS also adds entries such as `pfz=`, `stack_guard=`,
and `malloc_entropy=` for libc; nothing in this layer reads them.

## System calls

`Source/Syscalls.rs` implements the file system calls. The ARM64 return rule
comes from xnu `bsd/dev/arm/systemcalls.c`: the kernel clears the carry flag
before dispatch and keeps N, Z and V. On success x0 holds the result and x1
is zero. On error x0 holds the Darwin errno, x1 is zero and the carry flag
(bit 29 of NZCV) is set.

Guest descriptors 0, 1 and 2 start as host stdin, stdout and stderr. The
guest can read from 0 and write to 1 and 2; the other direction returns
`EBADF`. `open` opens a host file at the guest path and returns the lowest
free descriptor. Supported `open` flags are the access mode (`O_RDONLY`,
`O_WRONLY`, `O_RDWR`), `O_APPEND`, `O_CREAT`, `O_TRUNC`, `O_EXCL`,
`O_NOFOLLOW`, and `O_CLOEXEC` (accepted and ignored). As in xnu `open1`,
`O_TRUNC` also truncates with `O_RDONLY`, `O_CREAT` works with `O_RDONLY`,
and `O_APPEND | O_TRUNC` truncates first and then appends. Other flags return
`EINVAL`. Paths are read up to Darwin's `PATH_MAX` (1024 bytes), and the
free descriptor limit is `MIN(RLIMIT_NOFILE soft limit, maxfilesperproc)`,
with `maxfilesperproc` at Darwin's `OPEN_MAX` (10240), as in xnu
`proc_limitgetcur_nofile`. The guest has no `setrlimit` call yet, so the soft
limit is the one it inherits from the host process.

`dup` returns the lowest free descriptor, and `dup2` puts a copy at the
number given by the guest. As in xnu, `dup2` with the same descriptor returns
it, and a target at or above the descriptor limit fails with `EBADF`. Both
share one open file description, so they share the file offset (`finishdup`
calls `fg_ref` on the same fileglob). Replacing an open target closes it;
closing one copy keeps the other open.

`lseek` accepts the whence values 0 to 4 (`SEEK_SET`, `SEEK_CUR`,
`SEEK_END`, `SEEK_HOLE`, `SEEK_DATA`). As in xnu `lseek`, a FIFO or TTY fails
with `ESPIPE` before the whence check. `SEEK_SET`, `SEEK_CUR` and `SEEK_END`
compute the new offset; a positive offset that overflows fails with
`EOVERFLOW`, and a negative result fails with `EINVAL` unless the descriptor
is a character device. `SEEK_HOLE` and `SEEK_DATA` call host `lseek` with the
Linux whence numbers. A bad whence fails with `EINVAL`. `unlink` removes a
file at a guest path and uses the same path reader as `open`; a directory
returns `EPERM` as on macOS.

Host Linux errno values are translated to Darwin values from xnu
`bsd/sys/errno.h` (for example Linux `EAGAIN` 11 becomes Darwin 35, and
`ENAMETOOLONG` 36 becomes 63). Errors with no mapping become `EIO`.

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
- System calls: `exit`, `read`, `write`, `open`, `close`, `unlink`, `dup`,
  `dup2`, `lseek`. Any other Darwin syscall returns an error from the runner.
- `open` uses host files directly. Paths are limited to 1024 bytes, and only
  the `open` flags listed above are supported.
- Descriptor 0 is read-only and descriptors 1 and 2 are write-only here.
  There is no `stat`, `mmap`, or pipe support yet.
- The guest gets the file path as `argv[0]` and the host environment as
  `envp`. The `apple` vector has only the `executable_path=` entry, and the
  path in it is `argv[0]`.
- One guest runs at a time in a process. FrostJIT reserves up to 64 TiB of
  host address space per CPU, so a parallel run waits for the running guest.
- `LC_UNIXTHREAD` entry points are rejected; only `LC_MAIN` runs.
- x86_64 code, fat binaries, and 32-bit Mach-O files are not supported.
