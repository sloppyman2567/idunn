# Architecture

Idunn is an experiment in running macOS ARM64 programs on x86_64 Linux.

A small Rust runner parses a 64-bit ARM64 Mach-O executable, loads the
libraries it needs, maps everything into a FrostJIT CPU, and starts at the
`LC_MAIN` entry point. Darwin system calls are called with `svc #0x80` and the
number in x16. It handles `exit` (1), `read` (3), `write` (4), `open` (5),
`close` (6), `unlink` (10), `dup` (41), `pipe` (42), `ioctl` (54), `msync` (65),
`munmap` (73), `mprotect` (74), `madvise` (75), `dup2` (90), `gettimeofday`
(116), `rename` (128), `mkdir` (136), `stat` (188), `fstat` (189), `mmap` (197),
`lseek` (199), `stat64` (338), `fstat64` (339) and `getdirentries64` (344), and
the calls about threads that [Threads](#threads) describes.

Like dyld, it treats a return from `main` as a call to `exit` with the returned
value: the link register points at libSystem's `exit`, or at a small exit
trampoline page mapped at `0x7f_0000_0000` in a program without libSystem.

## Dynamic loader

`Source/Loader.rs` does the part of dyld's work that comes before `main`. It
runs on the host and finishes every image in a copy of its file; the runner
then maps the copies. The rules below follow dyld's `Loader.cpp` and
`JustInTimeLoader.cpp`.

- **Finding libraries.** A name can start with `@executable_path`,
  `@loader_path` or `@rpath`. An `@rpath` name is tried in the `LC_RPATH`
  folders of the image that asks, then in those of the images that led to it.
  Other names are host paths. A file is loaded once, whatever its name was.
  A missing library stops the program unless it is a weak one.
- **Missing symbols.** Like dyld, the loader refuses a program that needs a
  library or symbol that is not there. With `--allow-missing` the program
  starts, and each missing symbol gets an address that is never mapped. Any
  use of it faults, and the runner names the symbol.
- **Order.** An image's own libraries are loaded first, then the libraries of
  each of them. This order decides who wins when several images define a symbol.
- **Addresses.** The program keeps its own address. Libraries follow it
  directly, in load order.
- **Symbols.** `Source/Exports.rs` reads the exports trie. An import names the
  library it expects the symbol in, and that library's re-exports count too.
  Flat imports take the first image that has the symbol. Weak definitions are
  searched in all images with the `MH_WEAK_DEFINES` flag, and an ordinary
  definition beats a weak one. A missing weak import becomes address 0.
- **Fixups.** `Source/Fixups.rs` handles chained fixups in the pointer formats
  `DYLD_CHAINED_PTR_64` and `DYLD_CHAINED_PTR_64_OFFSET`, with all three import
  formats. `Source/Opcodes.rs` handles the older format in `LC_DYLD_INFO`: rebases
  first, then binds and lazy binds, then weak binds, which replace what the
  others wrote unless the symbol is missing. Lazy binds are not left for the
  first call, so a missing function stops the program before it starts.
  Afterwards segments with `SG_READ_ONLY`, such as `__DATA_CONST`, are mapped
  without write access.
- **Start functions.** Functions in `__mod_init_func` and `__init_offsets` run
  before `main` with `main`'s arguments. An image's libraries go first, except
  upward ones, which wait until the rest is done. A few instructions after the
  exit trampoline call them from a table and then jump to `main`. Without any
  start functions the CPU begins at `main`.

- **Thread-local variables.** No image is loaded later, so the loader gives
  each one a part of a single block and writes a variable's place in that block
  into its descriptor. Every thread gets a copy of the block.

## Threads

Every guest thread is a host thread with a FrostJIT CPU of its own, and all
CPUs share the guest's memory. `Source/Process.rs` has the loop that each thread
runs: guest code until a system call, then the call, then guest code again.

- **Pauses.** FrostJIT changes mappings and creates CPUs only while no CPU runs.
  `Guest::pause` in `Source/Machine.rs` stops them all for such a change, so
  `mmap`, `munmap`, `mprotect` and new threads cost every thread a moment. A
  thread that waits in the host is not running and holds nobody up.
- **Copying.** The host copies to and from guest memory while other threads run.
  A read-write lock keeps the pages mapped meanwhile.
- **System calls.** `bsdthread_register` (366) names the function where threads
  begin, `bsdthread_create` (360) starts one there with the registers that
  xnu's libpthread sets, and `bsdthread_terminate` (361) ends it and unmaps its
  stack. `thread_selfid` (372) returns its number, `__semwait_signal` (334)
  only sleeps, and the platform call `0x80000000` sets the thread register. The
  only Mach trap is `swtch_pri` (-59), for `sched_yield`.
- **Waiting.** `Source/Waits.rs` implements `ulock_wait` (515), `ulock_wait2`
  (544) and `ulock_wake` (516). The guest's locks change memory with atomic
  instructions and call these only when a thread has to sleep.
- **System call state.** One lock guards the descriptors and mappings. `read` and
  `write` do not hold it, because they may wait.
- **The end.** The first `exit`, or the first fault, ends the process: all CPUs
  stop, and threads that sleep or wait for a descriptor wake up. Without
  `exit`, the process ends with its last thread and status 0.

libSystem's side is in `Thread.c`, `Lock.c`, `Key.c` and `Clock.c`. A thread has
one mapping with a guard page, its stack, its `struct thread` and its
thread-local variables. TPIDRRO_EL0 points to the `struct thread`, whose start
has the layout that the macOS headers use. libSystem must not use
`_Thread_local` itself: `ld64.lld` writes a wrong descriptor in the library that
defines `_tlv_bootstrap`. Its own data for each thread goes into `struct thread`.

## libSystem

Programs name `/usr/lib/libSystem.B.dylib` for the C library. macOS keeps it in
the dyld cache, and ours is embedded in the `idunn` binary:
`Tools/Build.rs` compiles `Source/LibSystem/` with `clang` and `ld64.lld`, and
`Source/SystemLibraries.rs` hands it to the loader before it looks at files.

It is ARM64 code that runs in the guest and reaches the host only through
Darwin system calls. Callbacks such as `qsort`'s and `atexit`'s therefore need
no bridge. It is written from the public interfaces, without Apple code.

- **Contents.** `mem*` and `str*` functions, the heap, streams and the `printf`
  and `scanf` families, `<ctype.h>` for the C locale, `strtol`, `strtod` and
  their relatives, `qsort`, `bsearch`, `rand`, the environment, directories,
  `time`, `atexit` and `exit`, clocks and sleeping, wrappers for the system calls
  above, and the `__*_chk` functions of the macOS headers. For threads there
  are the `pthread` functions, except cancelling, signals and priorities, and
  `os_unfair_lock`.
- **Threads.** The heap, streams, the environment and the list of exit functions
  have locks. As on macOS, a few functions such as `strtok` and `readdir` are
  for one thread at a time.
- **Layout.** Inline functions of the macOS headers read `FILE`,
  `_DefaultRuneLocale` and `struct stat` directly, so these keep the macOS layout.
- **Exit.** As with dyld, a return from `main` goes to `exit` in libSystem, which
  runs the exit handlers and writes out buffered text. A program without
  libSystem returns to the exit trampoline.
- **Real numbers.** `printf` and `strtod` convert exactly and round half to even.
  Numbered arguments and wide characters return an error.
- **CPU.** The library is compiled for baseline ARMv8.0 with the atomic
  instructions of ARMv8.1. Mac programs are usually compiled for the M1, and FrostJIT lacks some of its instructions.

## SDL2

Many Mac games use SDL2 for their window, input and sound. The real macOS
library needs Cocoa and Metal, so the loader replaces `libSDL2-2.0.0.dylib` and
`libSDL2_mixer-2.0.0.dylib` with ours, whatever folder the program names.
`Tools/Build.rs` builds them like libSystem, from `Source/Sdl2/` and
`Source/Sdl2Mixer/`.

- **In the guest.** Surfaces, sound mixing and conversion, and locked texture
  pixels, because programs read those structures directly.
- **On the host.** Windows, renderers, textures, events, controllers and sound
  output. The guest library calls the host's SDL2 with `svc #0x4d` and a
  function number in x16. `Source/Sdl2/Bridge.def` lists the functions with
  their arguments, and both sides read it. `Source/HostSdl.rs` copies what
  pointers lead to, so the host never sees a guest address. It opens
  `libSDL2-2.0.so.0` at the first call; other programs do not need it.
- **Adding a function** takes a line in `Bridge.def` and a C function in
  `Source/Sdl2/`. Arguments are integers and pointers, at most six.
- **Sound.** Each sound device has a guest thread, as in SDL2, that calls the
  program's sound function and queues the result on the host. It keeps up to
  two buffers queued, and `SDL_LockAudioDevice` keeps it out of the function.
- **Threads.** `Source/Sdl2/Thread.c` has SDL2's threads, locks and atomic
  operations. They are built on pthreads and never reach the host.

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
is zero, except `pipe`, which returns its two descriptors in x0 and x1 (xnu
`pipe` stores them in `retval[0]` and `retval[1]`, and
`arm_prepare_u64_syscall_return` copies both for an `int` return). On error
x0 holds the Darwin errno, x1 is zero and the carry flag (bit 29 of NZCV) is
set.

Guest descriptors 0, 1 and 2 start as host stdin, stdout and stderr. The
guest can read from 0 and write to 1 and 2; the other direction returns
`EBADF`. The runner does not buffer the standard streams, so the host file
offset moves only by the bytes the guest used.

`read` and `write` fail with `EINVAL` for a count above `INT_MAX`, before the
descriptor check (xnu `read_internal` and `write_internal`). A read from a
regular file fills the count unless the file ends. A read from a FIFO,
terminal or other device does one host read and returns the bytes that are
ready. A bad guest buffer returns `EFAULT`, even when earlier 64 KiB chunks
were copied. A regular file's offset then stays at the start of the chunk
that failed.

`open` opens a host file at the guest path and returns the lowest free
descriptor. Supported `open` flags are the access mode (`O_RDONLY`,
`O_WRONLY`, `O_RDWR`), `O_APPEND`, `O_CREAT`, `O_TRUNC`, `O_EXCL`,
`O_NOFOLLOW`, and `O_CLOEXEC` (accepted and ignored). As in xnu `open1`,
`O_TRUNC` also truncates with `O_RDONLY`, `O_CREAT` works with `O_RDONLY`, and
`O_APPEND | O_TRUNC` truncates first and then appends. Other flags return
`EINVAL`. As in xnu `open1`, the flags are checked first, then the call takes
a descriptor, and only then reads the path, so `EMFILE` never creates or
truncates a file. The sticky bit of the create mode is cleared. Paths are read
up to Darwin's `PATH_MAX` (1024 bytes), and the free descriptor limit is
`MIN(RLIMIT_NOFILE soft limit, maxfilesperproc)`, with `maxfilesperproc` at
Darwin's `OPEN_MAX` (10240), as in xnu `proc_limitgetcur_nofile`. The guest
has no `setrlimit` call yet, so the soft limit is the one it inherits from the
host process.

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

`pipe` takes no user arguments. As in xnu `pipe` (`bsd/kern/sys_pipe.c`),
the read end is descriptor 0 of the return area and the write end is
descriptor 1; an ARM64 syscall returns them in x0 and x1. Each end takes the
lowest free descriptor, and if two slots are not free the call fails with
`EMFILE` without using a slot. A read on the write end or a write on the
read end fails with `EBADF` (xnu `read`/`write` check `FREAD`/`FWRITE`). A
write after the read end closes fails with `EPIPE`. Closing the read end
drops unread pipe data, and `fstat` on the write end then reports `st_size`
0. `lseek` on either end fails with `ESPIPE` before the whence check. A pipe
read into a guest buffer that faults returns `EFAULT` and keeps the bytes in
the pipe for the next read, as xnu `pipe_read` does when `uiomove` fails.
`fstat` on a pipe uses xnu `pipe_stat`: mode `S_IFIFO | 0660`, zero
`st_dev`, `st_nlink` and `st_rdev`, `st_blksize` `max(PIPE_SIZE, buffer
size)` with `PIPE_SIZE` 16384, `st_size` bytes buffered, `st_blocks` as
`ceil(st_size / st_blksize)`, the process uid and gid, per-end timestamps,
and a unique inode number. As in xnu `choose_pipespace`, the pipe buffer
starts at 512 bytes and grows through the `pipesize_blocks` sizes up to
65536 when a write needs more space. The write end uses the read buffer and
reports `st_blksize` 16384 after the read end closes.

`stat` (188) and `fstat` (189) fill xnu's `user64_stat` layout (120 bytes).
`stat64` (338) and `fstat64` (339) fill `user64_stat64` (144 bytes), which is
also the layout of `struct stat` for ARM64 programs. Fields are written in
the xnu `bsd/sys/stat.h` order: `st_mode` type bits come from xnu
`_s_ifmt.h`, `st_nlink` is capped at 65535, device numbers use Darwin
`makedev(major, minor) = (major << 24) | minor` and come from host device
numbers, so they do not match macOS device numbers for the same device;
spares are zero, and birth time is zero because the host metadata has no
creation time. `fstat` gets file metadata from the open descriptor, or
`pipe_stat` for a pipe, and uses `/proc/self/fd` for the standard streams.
When a standard stream is an anonymous host pipe, `fstat` uses the
`pipe_stat` fields above with `st_size` from FIONREAD; otherwise it uses the
host `/proc/self/fd` metadata. `stat` follows symlinks because xnu
`fstatat_internal` is called with flag 0. Lookup happens before copyout:
a missing path with a bad buffer returns `ENOENT`; `fstat` checks the
descriptor first, so a bad descriptor returns `EBADF` even with a bad
buffer. Path and buffer faults return `EFAULT`, paths over 1024 bytes return
`ENAMETOOLONG`, and host metadata errors map to the Darwin errors in
`stat(2)` (`ENOENT`, `ENOTDIR`, `EACCES`, `ELOOP`, `EIO`).

`mmap` (197), `munmap` (73), `mprotect` (74) and `madvise` (75) manage guest
memory. The checks, flags and protections come from xnu
`bsd/kern/kern_mman.c`, `osfmk/vm/vm_sanitize.c` and `bsd/sys/mman.h`.
`PROT_WRITE` and `PROT_EXEC` imply `PROT_READ`, and protection bits outside
`READ`, `WRITE` and `EXEC` are ignored. `mmap` accepts the Darwin flags listed
in `mman.h`. The runner treats every guest as using a current SDK, so unknown
flags fail with `EINVAL`. `MAP_JIT` is accepted only with `MAP_ANON` and no
shared, fixed or resilient flag; Idunn skips the code-signing entitlement
check, so unsigned programs can use it. For `MAP_ANON`, a zero-descriptor or
-1 `fd` is accepted; other descriptor values fail with `EINVAL`. A zero length
returns success with 0 unless `MAP_UNIX03` is set, which returns `EINVAL`.

The guest uses the 16 KiB user map page size of arm64 macOS (xnu
`mach_loader.c` sets `SIXTEENK_PAGE_SHIFT` on the task map, and the sanitizers
use `vm_map_page_mask(user_map)`). Page alignment and rounding below use that
size.

A non-fixed `mmap` rounds the requested length up to a page. A non-zero hint
is rounded up and used when it is free; otherwise the first free gap from
`0x2_0000_0000` is used, avoiding the Mach-O segments, stack and exit
trampoline recorded by the runner. `MAP_FIXED` needs a page-aligned address,
rounds the length up, unmaps the target range, and maps fresh zeroed pages
there. `MAP_32BIT` is accepted but the allocator does not promise an address
below 4 GiB.

As in xnu `mmap_sanitize`, the file position may be unaligned unless
`MAP_UNIX03` is set. The mapping then starts at the page that holds the
position, and a file mapping returns the address of the position. A
`MAP_FIXED` address must have the same offset in its page. These rules also
apply to the unused offset of `MAP_ANON`.

Only regular files can be mapped. A bad descriptor fails with `EBADF`, a
character device with `ENODEV`, and a pipe, FIFO or directory with `EINVAL`. A
descriptor that is not open for reading fails with `EACCES` (xnu allows it for
`PROT_NONE`). A shared mapping needs a writable descriptor for `PROT_WRITE`;
without one, its maximum protection has no write permission either.

- `MAP_SHARED` maps the host file into the CPU with `frost_cpu_map_shared`, so
  guest stores, `write` and other processes see the same bytes.
- `MAP_PRIVATE` copies the file when it is mapped. Later changes to the file
  do not show, which POSIX leaves open, and a big mapping costs memory.
- The rest of the last file page reads as zeros, and writes there do not reach
  the file. Whole 16 KiB pages after it are mapped but inaccessible, where
  macOS raises `SIGBUS`. They stay that way if the file grows later.

`msync` writes shared pages to the host file before it returns, unless
`MS_ASYNC`, `MS_KILLPAGES` or `MS_DEACTIVATE` is set; those calls only check
the range. An unaligned address, a zero length, or `MS_SYNC` with `MS_ASYNC`
fails with `EINVAL`, and a hole fails with `ENOMEM` after the mapped parts are
written. Pages without read access are skipped; the host writes them later.

`munmap` needs a page-aligned address and a non-zero length. It rounds the
end up to a page and removes that range; bad arguments fail with `EINVAL`.
`mprotect` needs a page-aligned address, rounds the length up, and fails with
`ENOMEM` when the range has an unmapped page. A zero length returns success.

`SyscallTable` keeps the current and maximum protection of each mapping, and
its kind: anonymous, `MAP_JIT`, private file or shared file. Mach-O segments
use their `initprot` and `maxprot`; anonymous memory and the stack allow every
protection. `mprotect` fails with `EACCES` when it asks for more than the
maximum, for example a writable `__TEXT`. As in xnu `load_segment`,
`__PAGEZERO` is not a mapping: it raises the lowest address of the map. Below
that address `MAP_FIXED`, `mprotect` and `madvise` fail with `ENOMEM`, and
`mmap` ignores a hint.

`madvise` accepts the xnu behaviors 0 to 9 and 11, returns `ENOTSUP` for
`MADV_PAGEOUT`, and fails with `EINVAL` for other values or an unmapped
range. As on arm64 macOS, `addr` 0 with a non-empty range fails with `EINVAL`
for `MADV_FREE` and `MADV_FREE_REUSABLE`. When the rounded end is above the
arm64 user map maximum `0x0000_7FFF_FE00_0000`, `vm_map_behavior_set` returns
`KERN_NO_SPACE`, so `madvise` fails with `ENOMEM`; otherwise a hole in the
range fails with `EINVAL`. A zero length succeeds for every accepted behavior
without looking at the map, because `mach_vm_behavior_set` returns early.
`MADV_ZERO` fills the range with zeros. It stops at the first mapping that
cannot be zeroed: `EPERM` for read-only, executable, `MAP_JIT` or shared file
memory, and `ENOTSUP` for private file memory, which includes the file part of
Mach-O segments. `MADV_ZERO_WIRED_PAGES` fails with `EPERM` for a read-only or
`MAP_JIT` mapping. The other behaviors are accepted but do not discard pages
yet, and their per-entry checks are not modeled. The guest still has no
`mincore`, `mlock` or `mremap`.

Host Linux errno values are translated to Darwin values from xnu
`bsd/sys/errno.h` (for example Linux `EAGAIN` 11 becomes Darwin 35, and
`ENAMETOOLONG` 36 becomes 63). Errors with no mapping become `EIO`.

## Layout

- `Source/` holds the Rust library and the `idunn` command.
- `Source/LibSystem/`, `Source/Sdl2/` and `Source/Sdl2Mixer/` hold the guest's
  own C libraries.
- `Tests/` holds integration tests and a small Mach-O fixture builder.
- `Fixtures/` holds source for real Mach-O test programs built with
  `clang` and `ld64.lld`. `Fixtures/Dynamic/` is one program with its
  libraries.
- `Tools/Build.rs` builds `libfrostjit.a` from the submodule and links it.
  It always uses FrostJIT's release profile and ignores an exported
  `CXXFLAGS`, which would replace the flags FrostJIT's Makefile needs.
- `External/frostjit/` is the FrostJIT submodule. The build uses its
  standalone CPU library and the C API in `Include/FrostJIT/frost_cpu.h`.
- `Docs/` holds design notes and the README's pictures.

Top-level folder names use TitleCase.

## Current limits

- Only `MH_EXECUTE` files with ARM64 code and an `LC_MAIN` command run.
- libSystem is the only macOS library, and most of it is missing: math,
  signals, sockets, dates, wide characters, locales and Grand Central Dispatch.
  A program that needs a missing function stops before it starts, with the
  function's name.
- Threads cannot be cancelled or suspended, and priorities have no effect.
  `CLOCK_PROCESS_CPUTIME_ID` and `CLOCK_THREAD_CPUTIME_ID` are missing.
- A thread that writes to a full FIFO at the same time as another one, or that
  reads a FIFO or device together with another one, can delay the end of the
  process until its call returns. So can one inside a host SDL2 call.
- SDL2 has threads, the functions that Chocolate Doom needs and few more. Missing
  are OpenGL, Metal, window surfaces, recording, alpha blending and color
  keys between surfaces, and formats other than 8-bit with a palette and
  32-bit. Dropped files are not reported, and `SDL_TLSSet` takes no destructor.
  SDL2_mixer plays no music files.
- `ioctl` knows only the size of a terminal window. `system` fails, because
  there are no processes.
- `abort` ends the program with status 134, because there are no signals.
- arm64e pointer formats, resolver functions, `-init` functions
  (`LC_ROUTINES_64`) and lazily loaded libraries are rejected. Old-style
  termination functions (`__mod_term_func`) are ignored.
- Start functions do not get dyld's fifth argument, `ProgramVars`.
- There is no `dlopen`.
- Segments whose file size is larger than their memory size are rejected,
  using the same rule as dyld.
- System calls: `exit`, `read`, `write`, `open`, `close`, `unlink`, `dup`,
  `pipe`, `ioctl`, `msync`, `munmap`, `mprotect`, `madvise`, `dup2`,
  `gettimeofday`, `rename`, `mkdir`, `getdirentries64`, `stat`, `fstat`,
  `mmap`, `lseek`, `stat64`, `fstat64`, and those listed under
  [Threads](#threads). Any other Darwin syscall returns an error from the
  runner.
- `open` uses host files directly. Paths are limited to 1024 bytes, and only
  the `open` flags listed above are supported.
- Descriptor 0 is read-only and descriptors 1 and 2 are write-only here.
  There is no `lstat`, `fstatat`, or `setrlimit` support yet.
- `mincore`, `mlock`, `mremap`, and actual page discard by `madvise` are not
  implemented yet.
- Writable and executable memory is allowed without `MAP_JIT`. arm64 macOS
  does not allow both at once for a normal mapping.
- A read from a pipe, FIFO or device into a bad buffer can lose the bytes.
  Only guest `pipe` descriptors keep them for the next read.
- `MAP_TPRO` is accepted only with its protection check and has no TPRO
  enforcement. Special xnu protection markers `VM_PROT_TRUSTED` and
  `VM_PROT_STRIP_READ` are not supported; only `READ`, `WRITE` and `EXEC` are
  used.
- There is no signal delivery. A write to a pipe with no reader returns
  `EPIPE`, but the guest does not receive `SIGPIPE` as on macOS.
- The guest has its own `pipe` descriptors. Standard streams use the host
  descriptors. `fstat` uses `pipe_stat` fields when a standard stream is an
  anonymous pipe and `/proc/self/fd` metadata otherwise; pipe buffer growth
  through a standard stream is not tracked.
- The guest gets the file path as `argv[0]` and the host environment as
  `envp`. The `apple` vector has only the `executable_path=` entry, and the
  path in it is `argv[0]`.
- One guest runs at a time in a process. FrostJIT reserves up to 64 TiB of
  host address space per CPU, so a parallel run waits for the running guest.
- `LC_UNIXTHREAD` entry points are rejected; only `LC_MAIN` runs.
- x86_64 code, fat binaries, and 32-bit Mach-O files are not supported.
