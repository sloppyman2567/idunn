# Architecture

Idunn is an experiment in running ARM64 programs for macOS and iOS on x86_64 Linux.

A small Rust runner parses a 64-bit ARM64 Mach-O executable, loads the
libraries it needs, maps everything into a FrostJIT CPU, and starts at the
`LC_MAIN` entry point. Darwin system calls are called with `svc #0x80` and the
number in x16. The constants whose names start with `DARWIN_` in
`Source/Syscalls.rs`, `FileCalls.rs`, `Sockets.rs`, `ExtendedAttributes.rs`, `SystemInfo.rs` and
`Process.rs` are the calls that it handles. [Threads](#threads), [Signals](#signals) and
[System calls](#system-calls) describe them.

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
  Other names are host paths. A library of the system (`/usr/lib`, `/System/Library`) that
  is not there is also looked for below `~/.local/share/idunn/Libraries` (or the same in
  `XDG_DATA_HOME`), where the user can add some. A file is loaded once, whatever its name was.
  A missing library stops the program unless it is a weak one.
- **Universal files.** Programs and libraries can have parts for several processors.
  `arm64_part` in `Source/MachO.rs` finds the one for ARM64, and everything after that sees
  only this part. Files with 64-bit offsets work as well, also as programs, which xnu does not start.
- **Missing symbols.** Like dyld, the loader refuses a program that needs a
  library or symbol that is not there. With `--allow-missing` the program
  starts, and each missing symbol gets an address that is never mapped. Any
  use of it faults, and the runner names the symbol.
- **Stand-ins.** With `--stub-missing` the program goes on as well as it can, and
  standard error names each missing thing when it is used for the first time.
  `Source/Missing.rs` makes a slot in memory for each symbol when the program or a
  library is loaded, so there is no list to keep. A missing class is a real, empty class below
  `NSObject`. Everything else is a constant that holds its own name as a string. This
  goes for the symbols of a library that is weak as a whole or not there at all too, but not
  for a single weak symbol of a library that is there, which programs look at before they use it. A
  symbol does not tell if it is a function, but the slots are not code: a call
  faults, and `Source/Process.rs` returns zero from it. A method that nobody has is
  a message to nil, except that `init...` returns the object; this counts for our own
  classes too. This is for finding out what a program needs, not for using it:
  constants have the wrong values, reading one is not reported, and results that
  are structures in memory stay as they were.
- **iOS.** Frameworks there have no `Versions` folder, and our libraries are found under
  those names too. A program says in its header that it is for iOS
  (`dyld_get_active_platform`), and then gets a home folder of its own, below. What it sees on the
  screen is the work of UIKit, below.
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
- **Replaced functions.** A library that is loaded with the program can put its functions in the place of
  others (`__interpose`), such as a heap in the place of `malloc`. The loader reads these pairs first, and then
  every other image and `dlsym` get the new function. The library itself keeps the old one. libSystem is
  linked with `-interposable`, because it is many libraries on macOS, whose calls of each other are replaced too.
- **Start functions.** Functions in `__mod_init_func` and `__init_offsets` run
  before `main` with `main`'s arguments. An image's libraries go first, except
  upward ones, which wait until the rest is done. A few instructions after the
  exit trampoline call them from a table and then jump to `main`. Without any
  start functions the CPU begins at `main`. With libSystem, a call of its
  `idunn_image_starts` comes before each image's functions, so that `libobjc` can
  send `+load` at the right time.
- **List of images.** The runner writes the images, their names and the order in
  which they start behind the exit trampoline. libSystem's `Images.c` reads them
  for `_dyld_get_image_header`, `getsectiondata` and their relatives.

- **Thread-local variables.** The loader gives each image a part of a single block and
  writes a variable's place in that block into its descriptor. Every thread gets a
  copy of the block, with 256 KiB to spare for libraries that come later.
- **Later libraries.** `dlopen` traps to the host, where `Source/LateLibraries.rs` lets
  the same loader find, fix up and map the library and what it needs, at addresses that
  mmap leaves alone. If any part of it fails, nothing stays. The host writes new tables
  of all images next to the library and never changes the old ones, which other threads
  may be reading. The rest happens in libSystem's `Images.c`, in dyld's order: new
  thread-local variables for all threads, libobjc's classes and categories, functions
  that want to know about images, and then `+load` and start functions. `dlsym` follows
  dyld's rules for handles and `RTLD_NEXT` and its relatives. Nothing is ever unloaded, and
  `dladdr` finds the image but no symbol. Bundles (`MH_BUNDLE`) load like libraries.

## Threads

Every guest thread is a host thread with a FrostJIT CPU of its own, and all
CPUs share the guest's memory. `Source/Process.rs` has the loop that each thread
runs: guest code until a system call, then the call, then guest code again.

- **Pauses.** FrostJIT changes mappings and creates CPUs only while no CPU runs.
  `Guest::pause` in `Source/Machine.rs` stops them all for such a change, so
  `mmap`, `munmap`, `mprotect`, `dlopen` and new threads cost every thread a moment. A
  thread that waits in the host is not running and holds nobody up.
- **Copying.** The host copies to and from guest memory while other threads run.
  A read-write lock keeps the pages mapped meanwhile.
- **System calls.** `bsdthread_register` (366) names the function where threads
  begin, `bsdthread_create` (360) starts one there with the registers that
  xnu's libpthread sets, and `bsdthread_terminate` (361) ends it and unmaps its
  stack. `thread_selfid` (372) returns its number, `__semwait_signal` (334)
  only sleeps, and the platform call `0x80000000` sets the thread register. The
  Mach traps are `swtch_pri` (-59), for `sched_yield`, `thread_self_trap` (-27) and those of ports. They
  return their result in x0 and leave the carry flag alone. The first thread's port is 0x103 and the program's own
  0x203, as on macOS.
- **Other threads.** `thread_suspend`, `thread_resume` and `thread_get_state` (`ARM_THREAD_STATE64` and
  `ARM_NEON_STATE64`) trap with `svc #0x55`. Garbage collectors stop threads with them. A CPU
  that runs gets a stop. A thread in a system call has left its registers in its `ThreadState`
  (`Source/Machine.rs`), finishes the call, and stays out of guest code until it is resumed. A
  thread that ends gives up its port before `pthread_join` returns.
  **Not there:** `thread_set_state` and other kinds of state.
- **Waiting.** `Source/Waits.rs` implements `ulock_wait` (515), `ulock_wait2`
  (544) and `ulock_wake` (516). The guest's locks change memory with atomic
  instructions and call these only when a thread has to sleep.
- **System call state.** One lock guards the descriptors and mappings. `read` and
  `write` do not hold it, because they may wait.
- **The end.** The first `exit`, deadly signal or unhandled fault ends the
  process: all CPUs stop, and threads that sleep or wait for a descriptor wake up. Without
  `exit`, the process ends with its last thread and status 0.

libSystem's side is in `Thread.c`, `Lock.c`, `Key.c` and `Clock.c`. A thread has
one mapping with a guard page, its stack, its `struct thread` and its
thread-local variables. The start of `struct thread` has the layout that the
macOS headers use. TPIDRRO_EL0 points to its last part, `values`, because
compiled programs such as Unity and Swift's library read a thread's values there
without a call. The slots are numbered as in Apple's libpthread: 0 to 9 have a
fixed meaning (we fill the thread, the address of `errno` and the Mach port),
10 to 255 belong to Apple's libraries, and `pthread_key_create` begins at 256.
libSystem must not use `_Thread_local` itself: `ld64.lld` writes a wrong
descriptor in the library that defines `_tlv_bootstrap`. Its own data for each
thread goes into `struct thread`, before `values`.

## Signals

`Source/Signals.rs` follows xnu's `kern_sig.c` and `unix_signal.c`.

- **Delivery.** A signal waits in a set of its thread or of the process. Each
  thread looks at the sets before it goes back to guest code. `Machine::interrupt`
  makes a thread look: it stops the CPU, or wakes a thread that waits in `poll`,
  `ulock_wait` or a sleep.
  An ending thread first calls `__disable_threadsignal` (331), so that no signal
  gets lost in it.
- **Handlers.** The registers go onto the guest's stack in macOS's layout, and
  the guest continues in libSystem's trampoline, which calls the handler and
  then `sigreturn` (184). Handlers can change the saved registers, use a signal
  stack, and leave with `siglongjmp`.
- **Interrupted calls.** `read`, `write` and waiting for a lock run again if
  the handler has `SA_RESTART`. Others return `EINTR`, as in xnu.
- **From outside.** When a program sets or blocks a signal, the host gets a
  handler that only notes it, and a thread named `signals` passes it on.
  Otherwise the host's default action does the right thing already. The host's
  SIGILL, SIGTRAP, SIGFPE, SIGBUS and SIGSEGV belong to FrostJIT and are never
  passed on.
- **Faults.** A guest's bad memory access or instruction becomes SIGSEGV, SIGBUS,
  SIGILL or SIGTRAP if the program handles it. If not, Idunn stops with a
  message that says what happened.
- **Death.** When a signal ends the guest, Idunn sends itself the same signal, so
  that a shell sees the usual status. It leaves no core file, which would show
  FrostJIT and not the program.

## libSystem

Programs name `/usr/lib/libSystem.B.dylib` for the C library. macOS keeps it in
the dyld cache, and ours is embedded in the `idunn` binary:
`Tools/Build.rs` compiles `Source/Libraries/LibSystem/` with `clang` and `ld64.lld`, and
`Source/SystemLibraries.rs` hands it to the loader before it looks at files.
The table `GUEST_LIBRARIES` in `Tools/Build.rs` lists all of our libraries.

It is ARM64 code that runs in the guest and reaches the host only through
Darwin system calls. Callbacks such as `qsort`'s and `atexit`'s therefore need
no bridge. It is written from the public interfaces, without Apple code.

- **Contents.** `mem*` and `str*` functions, the heap, streams and the `printf`
  and `scanf` families, `<ctype.h>` for the C locale, `strtol`, `strtod` and
  their relatives, `qsort`, `bsearch`, `rand`, the environment, directories,
  `getcwd`, `realpath`, temporary files, extended attributes, `<err.h>`,
  `time`, `atexit` and `exit`, clocks and sleeping, wrappers for the system calls
  above, `getopt_long`, `sysconf`, `sysctl`, signals and `setjmp`, and the
  `__*_chk` functions of the macOS headers. For threads there are the `pthread`
  functions, except cancelling and priorities, and `os_unfair_lock`. `Blocks.c` has
  the functions that blocks need.
- **Exceptions.** `Unwind.c` has the `_Unwind_*` functions. It reads the compact
  `__unwind_info` of an image and the DWARF in `__eh_frame` for the functions that
  the compact form cannot describe. The walk ends at `exit`, which `main` returns
  to. Hand-written frames that an exception can cross need `.cfi` lines.
- **Threads.** The heap, streams, the environment and the list of exit functions
  have locks. As on macOS, a few functions such as `strtok` and `readdir` are
  for one thread at a time.
- **Layout.** Inline functions of the macOS headers read `FILE`,
  `_DefaultRuneLocale` and `struct stat` directly, so these keep the macOS layout.
- **Exit.** As with dyld, a return from `main` goes to `exit` in libSystem, which
  runs the exit handlers and writes out buffered text. A program without
  libSystem returns to the exit trampoline.
- **Math.** `Math.c` does what takes one instruction or only moves bits. The host's
  math library computes the rest, such as `sin` and `pow`: the guest traps with
  `svc #0x4e`, and `Source/HostMath.rs` answers. `Math.def` lists these functions, and
  a test compares its order with the host's table. A call leaves the translated code,
  so programs that do little else are slow. `long double` is `double`, as on macOS.
- **Dates.** `Date.c` reads the host's zone files (TZif) and the rules in `TZ`.
  `/etc/localtime` is the zone if `TZ` is not set.
- **Names of computers.** `Hosts.c` has `getaddrinfo`, `getnameinfo`, `gethostbyname`, the texts of
  addresses, `/etc/services` and `getifaddrs`. The guest traps with `svc #0x56`, and
  `Source/HostNames.rs` asks the host's C library, so the user's name servers and `/etc/hosts` count.
  Each question gets a thread of the host, because an answer can take many seconds and nothing
  can interrupt it. The guest's thread waits in `Guest::poll`, so signals and the end of
  the process do not wait for the answer. Interfaces have the host's names, such as `lo` and not `lo0`.
- **Users.** `Users.c` reads `/etc/passwd` and `/etc/group`. Users that only a network
  service knows are not found.
- **One heap, one locale.** Every malloc zone that libSystem makes is the same one, with macOS's table of
  functions, because SQLite calls them there. A program can register a zone of its own. `free` and the like ask
  it first, and if it is the first one, all memory comes from it. libSystem's own keeps no list of blocks, so it has
  nothing to enumerate and no statistics. `newlocale` knows only the C locale.
- **Programs that make code.** `sys_icache_invalidate` tells FrostJIT which code has
  changed. `pthread_jit_write_protect_np` does nothing: `MAP_JIT` memory can be written and
  run at the same time.
- **Mach semaphores.** `Semaphore.c` keeps them in the program's memory, with xnu's results.
  Their names are above those of threads. A signal does not end a wait with `KERN_ABORTED`,
  waiting threads have no order, and `semaphore_signal_all` and the calls that signal and
  wait at once are missing.
- **Mach ports.** `Source/Ports.rs` keeps the names and rights of a program, with xnu's results, and answers to
  xnu's own trap numbers. `Port.c` calls them, with `svc #0x5a` for what is a message to the kernel on macOS.
  A port is a pair of Unix sockets, so the host's kernel keeps the queue and carries rights to other programs
  (`Source/PortMessages.rs`): the receive right has both ends, a send right one. A send right notices from its
  socket that the receiver is gone. Each also has the writing end of a pipe, which tells the receiver that no send
  right is left. Memory in messages is copied. A thread of the host, "ports", waits for what happens by
  itself: notifications (no senders, dead name, port destroyed), and other programs that look up a name.
  The child of `fork` starts without rights. The names of the program itself, its threads and semaphores
  count as send rights that never end.
- **Names of services.** `bootstrap_check_in` makes a port and a listening socket in the kernel's abstract names,
  `idunn/<user>/<name>`, which end with the port. `bootstrap_look_up` gets a send right from there. Only programs
  of the same user and network namespace reach each other. There is no launchd, so services of macOS are unknown names.
- **Not there for ports:** the ports of tasks and threads in messages, and exceptions: `task_set_exception_ports`
  keeps the ports and gives them back, but nothing is sent to them, so a crash reporter hears of no crash.
  Notifications have the program itself as their sender and not the kernel, and get lost if the queue is full.
  A queue holds what the socket takes, and not 5 messages. `MACH_NOTIFY_SEND_POSSIBLE`, vouchers, guards,
  `mach_port_construct` and names that the program chooses are missing.
- **Queues of events.** `kqueue` (362), `kevent` (363) and `kevent64` (369) use the host's epoll (`Source/Kqueue.rs`).
  Each event has a copy of its descriptor, or a timerfd, eventfd, pidfd or the sockets of a port, so reading
  and writing on one descriptor are two entries. What epoll reports is looked at again, with xnu's rules, before the
  program sees it. `close` and `dup2` end the events of a number, and a child of `fork` gets no queue. A regular file
  at its end is looked at every 20 ms, because Linux does not tell when it grows. **Not there:** `EVFILT_VNODE`, `EVFILT_SIGNAL`,
  `EVFILT_EXCEPT` and the rarer filters (`EINVAL`), and `NOTE_LOWAT`, `EVFILT_PROC` without `NOTE_EXIT`, and receiving a
  message with the event (`ENOTSUP`). The error of a socket is not in `fflags`, a listening socket always
  tells of 1 connection, and a file that is written always of 0 bytes.
- **Dispatch.** See below.
- **Real numbers.** `printf` and `strtod` convert exactly and round half to even.
  Numbered arguments and wide characters return an error. `swprintf` and `wcstod` go
  through these, for ASCII only.
- **CPU.** The library is compiled for baseline ARMv8.0 with the atomic
  instructions of ARMv8.1. Mac programs are usually compiled for the M1. FrostJIT has its
  instructions except some for pointer authentication, and `sysctl` reports the features
  that `frost_cpu_features` lists.

## Grand Central Dispatch

It is part of libSystem, as on macOS. `Dispatch.c` has objects, times, semaphores, groups,
`dispatch_once` and block objects, `Queue.c` the queues, `Source.c` timers and files, and
`Data.c` dispatch data.

- **Queues.** A queue starts work when its rules allow it and passes it to its target. Every
  chain ends at a global queue, whose work the pool's threads do, or at the main queue.
- **The pool** has a thread for each processor. If all are busy and none takes new work for
  10 ms, they probably wait for something, and it gets one more, up to 255. A thread
  without work ends after five seconds. Classes of quality decide which work is
  next, but threads have no priorities.
- **`dispatch_sync`** runs the call on the thread that asks, as on macOS. If the queue is
  busy, a worker waits for its turn and holds the queue for that thread. Only for the
  main queue does another thread do the work.
- **The main queue** runs in the main thread's run loop, which is in Foundation, or in
  `dispatch_main`. Our libraries talk through `idunn_on_main_queue` and
  `idunn_run_main_queue`.
- **Sources.** One thread, the manager, waits for all timers, delayed calls and files. It also looks
  after a pool that is stuck. There are timers, reading, writing, and sources that a program
  feeds itself.
- **Objects.** ARC treats queues as Objective-C objects. libSystem has only the room for
  their classes, and libobjc makes them at its start, as with blocks. Counting stays in
  libSystem, so programs without Objective-C do not need libobjc.
- **After `fork`** the child starts with an empty pool. Work of other threads is lost there.
- **Mistakes** such as a `dispatch_sync` to the own queue end the program with
  "BUG IN CLIENT OF LIBDISPATCH" on standard error.
- **Not there:** `dispatch_io`, sources for signals, processes and Mach ports, workloops, and
  names for worker threads.
- **Tests.** The tests of Apple's libdispatch (`swift-corelibs-libdispatch/tests`) can be compiled
  with macOS headers and run with Idunn.

## Log messages

`Source/Libraries/LibSystem/Log.c` has `os_log`. Nothing collects the messages here. As on macOS, a program
writes them to standard error if `OS_ACTIVITY_DT_MODE` is set, and `OS_ACTIVITY_MODE` set to `info`
or `debug` adds those levels. Without the first variable no level is enabled, so programs do not
even prepare their messages. LLDB's source describes the two variables, and Clang's `OSLog.h` how the
compiler packs the values of a message.

- Log objects are Objective-C objects like those of Grand Central Dispatch.
- Values marked as private are shown, because the user is the only one who sees them.
- **Not there:** signposts, activities, the meanings of values (such as `%{errno}d`, which is shown as
  a number), and the packed form that newer programs may send with `os_log_pack_send`.

## CommonCrypto

Its functions are in libSystem, as on macOS.

- **`Digest.c`** has MD5, SHA-1, SHA-2 and HMAC. A program gives the memory for a context, so ours has to
  fit into the sizes of `CommonDigest.h` and `CommonHMAC.h`.
- **`Cryptor.c`** has AES with ECB, CBC and CTR, through the processor's instructions for AES. A wrong
  padding is `kCCDecodeError`, as the header says; newer code of Apple's does not seem to report it.
- **Not there:** DES, 3DES, CAST, RC2, RC4 and Blowfish, and the modes CFB, OFB, XTS and GCM, which give
  `kCCUnimplemented`; `CCCryptorReset`, keys from passwords (`CCKeyDerivationPBKDF`), and MD2 and MD4.

## C++

`libc++.1.dylib` and `libc++abi.dylib` are LLVM's own, built from its sources for the
guest. macOS and iOS use the same library, so names and layouts fit the programs.

- **Sources.** The submodules `External/libcxx`, `External/libcxxabi` and
  `External/llvm-libc` come from Chromium's mirrors, which have one folder of LLVM's
  repository each. The whole repository is a hundred times larger. The commits have
  the same git trees as LLVM's tag `llvmorg-24-init`, where version 23 branched off.
  To check that, compare `git rev-parse HEAD^{tree}` with LLVM's tree for the folder.
  libc++ needs a few headers of `llvm-libc` to read numbers. After an update of one
  submodule the others have to follow to the same commit of LLVM.
- **`Source/Libraries/LibCxx/`** has no code. `Config/` holds the two headers that LLVM's CMake
  files would write, and `Include/` the C headers of macOS as far as libc++ and SQLite need them.
  Type names in there become part of C++ symbol names.
- **Two libraries.** As on macOS, `operator new`, exceptions and type information are in
  libc++abi, and libc++ leads to it. libSystem unwinds the stack.
- **Locales.** `Locale.c` in libSystem has the functions with `_l` that libc++ calls. Only
  the C locale exists: `std::locale("")` is that one whatever `LANG` says, and other
  names throw.
- **Not there:** the database of time zones (`std::chrono::get_tzdb`), and what LLVM marks
  as experimental.
- **Tests.** `Tests/Cxx.rs` needs no headers from Apple. LLVM's own tests in
  `External/libcxx/test/std` can be compiled the same way and run with Idunn.

## Other processes

`Source/Processes.rs` and libSystem's `Process.c` start programs and wait for them.

- **What runs.** A Mach-O file gets an Idunn of its own (`idunn --argv0 <name> <path>`, with
  `--allow-missing` or `--stub-missing` if this one has it). The option gives it a first argument that is not its
  path. Everything else, such as `/bin/sh`, is a program of this computer and runs
  directly. Scripts work with interpreters of both kinds.
- **`posix_spawn` (244)** has xnu's structures. Idunn works out which files the child gets
  under which numbers, and the host's `posix_spawn` starts it. That does not copy this
  process, so it is fast and safe with threads. `popen` and `system` use it.
- **`execve` (59)** puts the guest's files at their numbers and replaces this process. The
  numbers may be those of Idunn's own files, so after an error all are put back.
- **Descriptors.** Idunn takes over the descriptors it was started with. A guest's pipe never
  blocks on the host, so other programs get it opened again, with flags of its own.
- **`fork` (2).** Guest memory is private to a process, so the host's `fork` copies it.
  `Guest::fork` first takes every lock and stops every CPU, and FrostJIT's fork calls
  (`Cpu::fork`) do the same for the translator. Rust's standard library has a lock that a starting or
  ending thread takes, so host threads run in `threads::watched`, and a fork waits until none is
  in that part (`Source/Threads.rs`). The child is not suspended, and gets new wake-up
  events and a new thread for signals, and leaves through `Process::leave_child`, because
  the host's other threads are not there to wait for.
- **`wait4` (7)** sleeps on a pidfd for each child. For stopped children, groups, and kernels
  before 5.3 it looks every 20 ms.

## Objective-C

`Source/Libraries/LibObjc/` is our `/usr/lib/libobjc.A.dylib`. Like libSystem it runs in
the guest, because programs call it all the time and it calls their methods. It
is written from the public headers and from what clang writes
(`CGObjCMac.cpp`), without Apple code. `Runtime.h` has the structures.

- **Classes.** `Images.c` reads the tables of all images when `libobjc` starts. A
  class gets ready at its first use (`Class.c`): its methods are copied into lists
  of our own, categories are added, and its variables move if the superclass has
  grown. The compiler's tables stay as they are, except selector and protocol
  references and the class structure itself.
- **Messages.** `objc_msgSend` (`Message.c`) looks into the class's cache without
  a lock and jumps to the method. A miss saves the argument registers and calls
  `find_code`. Caches grow by being replaced, and old ones are never freed,
  because another thread may be reading one.
- **Shortcuts.** Flags of a class say whether it or a class above it replaces
  methods such as `retain` or `alloc`. If not, `objc_retain` and `objc_alloc` do the
  work without a message.
- **Counting.** An object's isa holds its class, some flags and up to 32,767 more
  users (`Object.c`). What does not fit, weak references and associated values are
  in tables outside of the object (`Weak.c`). Programs must use
  `object_getClass`, as on macOS. There are no tagged pointers.
- **Returned objects.** A method leaves an object in the autorelease pool and
  notes where it returns to. If `objc_claimAutoreleasedReturnValue` is called from
  right there, it takes the object out again (`Pool.c`).
- **Exceptions.** `Exception.c` has `@throw`, `@catch` and the personality function.
- **Blocks as objects.** Their classes are made at the start (`Block.c`).
  `imp_implementationWithBlock` has room for 4,096 methods at a time.
- **Swift.** `Swift.c` has what Swift's library needs, below.
- **Not there:** catching C++ exceptions as objects, and garbage
  collection. Of message forwarding, libobjc has only `objc_setForwardHandler`;
  Foundation does the rest.

## Swift

Swift's core library (`libswiftCore`) and its parts for Foundation, Dispatch, ObjectiveC,
CoreFoundation, CoreGraphics, Darwin, Network, os and StoreKit are not in Idunn, because only the Swift compiler of the
same version can build them. `Tools/Swift.sh` builds them from Swift's own source with the compiler
for Linux from swift.org, and puts them where the loader looks for added libraries.

- **The core** follows `Runtimes/Core` in Swift's source: half of the library is in Swift, and the
  runtime in C++ and Objective-C++. `Source/Libraries/Swift/Include` has the declarations that Apple's SDK
  would bring, written by us and only as far as the runtime uses them. It is linked against Idunn's
  own libraries. It was tried with Swift 6.4.4.
- **The other parts** (`libswiftFoundation` and so on) give Swift's types, such as `Date` and `Data`,
  to the Objective-C classes of Foundation. Apple stopped publishing them after Swift 5.4.3, so they
  come from that version's source and are compiled with the new compiler. What Apple added later is
  missing. The script leaves out what belongs to Combine, `URLSession`, `NSItemProvider` and
  CoreGraphics' drawing.
- **Network's part** is in no source after Swift 5.2.5. Only its files about paths, endpoints and
  errors are built, so there is no `NWConnection`, `NWListener` or `NWParameters`. Apple added
  `isConstrained` and `init(prohibitedInterfaceTypes:)` later; those are ours, in the script. An
  address from text needs `getaddrinfo`, which libSystem lacks.
- **The part for os** has log messages, also from Swift 5.2.5. Its file for signposts is left out.
  `Logger` and `OSAllocatedUnfairLock` are newer than any published source, so the script has its own.
  What programs call on them is compiled into the programs, so there is little more than the types.
- **The declarations** in `Source/Libraries/Swift/Include` are a module map of `[system]` modules, so that
  `NSUInteger` is `Int` in Swift. `BRIDGED_TO` names the Swift type of a class, and
  `Source/Libraries/Swift/Notes/Foundation.apinotes` has the other names that Swift gives. A class or function
  that Idunn does not have is `MISSING`: it is null in the finished library, and found without a new
  build of it once Idunn has it. Until then, using such a class gives nil or a memory fault.
- **Private methods.** The core library asks strings, arrays, dictionaries and sets for a few methods
  that Apple does not document, such as `_fastCStringContents:`. They are in
  `Source/Frameworks/Foundation/SwiftBridge.m`, and their names are from Swift's source.
- **Classes.** A Swift class is an Objective-C class too, and Swift finishes many of them at run
  time. When reading an image or a class from `objc_readClassPair`, libobjc checks the Swift
  marker. Stable Swift classes built for older systems can carry the legacy marker. If the low
  bit of Swift's `ClassFlags` is clear, libobjc changes it to the stable marker so Swift can use
  the class itself as type metadata for calls such as `super.init()`. This must happen before
  the first use. `object_getClass` still leaves unfinished classes for Swift to finish.
  `_objc_realizeClassFromSwift` says that a class is finished. A class whose size depends on
  another library has a function that is called before its first use, or a stub that stands for it.
- **Names.** `_TtC4Game6Player` is shown as `Game.Player`, and both names find the class. Swift
  gives names to classes of generic types only when somebody asks (`objc_setHook_lazyClassNamer`),
  and makes such classes when they are looked for by name (`objc_setHook_getClass`).
- **Tests.** `Fixtures/SwiftClasses.m` does by hand what Swift does with classes, so it needs no
  Swift. Swift's own `test/Interpreter` works well as an outside check of the core, and
  `test/stdlib/Test*.swift` in 5.4.3 of Foundation's part.
- **String bridging.** Swift finds `CFStringGetTypeID`, `CFGetTypeID` and two string hash
  functions with `dlsym`. Swift's ASCII buffers and strings exposed as `NSString` use the same
  hash as our strings. For more than 96 UTF-16 units, only the first, middle and last 32
  contribute along with the length. Calling `-hash` from `CFStringHashNSString` would recurse.
- **Concurrency** (`libswift_Concurrency`: `async`, `Task`, actors) follows `Runtimes/Core/Concurrency`. Tasks
  are jobs on libSystem's Dispatch queues, through `dispatch_async_swift_job`. Swift assumes that
  `mach_absolute_time` ticks 24 million times a second, as on Apple's computers. Ours counts nanoseconds, so the
  script changes that one line. Priorities have no effect, and a waiting task does not raise the
  priority of another one. The parts for Apple's frameworks have no `async` functions, as their sources are older.
  Swift's own `test/Concurrency/Runtime` is a good outside check.
- **StoreKit's Swift half** is `Source/Libraries/Swift/StoreKit.swift`, ours from Apple's documentation, and goes
  to `System/Library/Frameworks` in the folder for added libraries. There is no App Store: nobody can pay,
  the lists of purchases are empty, `Transaction.updates` waits, and asking for products or for
  `AppTransaction` throws `StoreKitError.unsupported`. `Transaction` and `Product` contain a `Never`, so that no value
  of them can exist. The Objective-C classes (`SKPaymentQueue` and others) are missing.
- **Not there:** Combine and SwiftUI, which are not open source.
  `DispatchData` cannot be used as an `NSData`.

## Foundation

`Source/Frameworks/Foundation/` is a small part of Apple's Foundation, written with ARC from
the public documentation. `Foundation.h` declares it, for our own files and for
the test program.

- **Three libraries.** Programs expect `NSArray`, `NSDictionary`, `NSDate`, `NSURL` and
  constant strings in CoreFoundation, and `NSString`, `NSFileManager` and others in
  Foundation. All of our code is in the library with CoreFoundation's name, and
  Foundation only re-exports it and libobjc. So does CFNetwork, where programs built by newer Xcodes
  look for the classes of web requests. `CoreFoundation.m` has the first of
  CoreFoundation's C functions, such as those for text, data, numbers, arrays and dictionaries that
  Firebase calls in Subway Surfers. Its objects are Foundation's. Type IDs identify the public
  class of a family, with a separate ID for booleans. An unknown type gives zero.
- **Clusters.** `NSString`, `NSArray`, `NSDictionary`, `NSNumber` and the changeable
  ones have no fields. `alloc` gives a class of ours with the storage, and a
  program's own subclass only has to answer the basic methods. `NSSet` and `NSData`
  have fields.
- **Index sets and the rest.** `IndexSet.m` keeps an index set as ranges in order that never
  touch. `Collections.m` has the methods that select, replace or store many objects, and
  `SortDescriptor.m` those that sort. What may run at once (`NSEnumerationConcurrent`) runs in
  order. An ordered set (`OrderedSet.m`) is an array with a set of the same objects. The members
  of `NSHashTable` and `NSPointerArray` (`Pointers.m`) can be weak, or no objects at all. So can the keys of
  `NSMapTable`, but then it has no `keyEnumerator`, and its values are always objects.
  `NSPointerFunctions` and the differences between collections are missing.
- **Constant objects.** Compilers write literals into the program as finished
  objects: `NSConstantString`, and newer ones also `NSConstantArray`,
  `NSConstantDictionary`, `NSConstantIntegerNumber`, `NSConstantFloatNumber` and
  `NSConstantDoubleNumber`. Their fields must keep the layout in clang's
  `CGObjCMac.cpp`. `@YES`, `@NO`, `@[]` and `@{}` are objects in our library.
  `idunn_never_free` turns off counting for all of these classes.
- **Text.** A string is ASCII or UTF-16. `Text.h` gives our own files direct access to
  it. Comparing goes unit by unit, without Unicode normalization, and only
  Latin, Greek and Cyrillic letters have upper and lower case. `Unicode.m` gives the four normal
  forms of a string, from ICU, and folds case, accents and width. The methods that depend on a
  language (`Localized.m`) have no rules of any language. `NSCharacterSet` holds all of Unicode,
  but its named sets know only the commonest scripts, and nothing beyond the first plane.
- **Regular expressions.** `Source/Frameworks/Foundation/Regex.m` calls `Source/HostRegex.rs` with
  `svc #0x54`. ICU compiles each pattern once. The guest holds a number for it and each
  search uses a separate matcher. All matches are found before the first block is called.
  Progress is never reported. Searches beyond 33,554,432 UTF-16 units report no match, and
  ICU's 100,000-step time limit ends a search with an internal error. Of
  `NSTextCheckingResult` only the kind for regular expressions exists, and `NSDataDetector` is
  missing.
- **Predicates.** `PredicateParser.m` reads the format strings of `NSPredicate` and `NSExpression`,
  as Apple's Predicate Programming Guide describes them. `MATCHES` uses the regular expressions
  above. Apple does not say which operators go first, so that is as in C. That `log:` has base 10
  is an assumption too. `CAST`, `FETCH`, assignments (`:=`), the
  operators for types of files (`UTI-CONFORMS-TO`, `UTI-EQUALS`) and functions of the program's own
  objects are missing: such a format throws, as one with a mistake does.
- **Locks.** `Lock.m` builds `NSLock`, `NSRecursiveLock`, `NSCondition` and `NSConditionLock` on
  libSystem's mutexes and conditions. Unlocking what is not locked prints a message.
- **URL requests.** Requests hold a URL, cache policy, timeout, headers and body. Copying
  a mutable request makes another mutable request, as Swift's `_MutableHandle` expects.
  [Sessions](#connections-to-servers) send them.
- **Languages.** `NSLocale` splits its identifier into language, script, country and variant. It
  has no data about them: there are no currencies or names to show, and the separators of
  numbers are always those of the C locale. The current one comes from the same variables
  as a bundle's languages, or is `en_US`.
- **Dates.** libSystem reads any zone of the host's database for `NSTimeZone` (`idunn_open_zone` in
  `Date.c`). The user's own zone comes from `TZ`, the link `/etc/localtime` or `/etc/timezone`; if
  `TZ` holds a rule and not a name, `NSTimeZone` says GMT. `Calendar.m` has the Gregorian calendar and
  the one of ISO 8601, which go back before 1582 without a gap. `DateFormatter.m` writes and reads the
  formats of Unicode's UTS 35. Names of months, days and zones and the four styles are English (USA)
  for every language. Dates in formats have milliseconds, as in ICU. Other calendars (only their names
  are there, which Swift reads), searching for the next matching date, formats from a template (`setLocalizedDateFormatFromTemplate:`), reading
  long names of zones, and the letters `b`, `B`, `g` and `U` are missing.
- **Number formats.** `NumberFormatter.m` rounds the shortest digits that mean the same double, as ICU does.
  It knows English separators and the symbols of a few currencies. Spelled-out numbers and
  currencies in words throw an exception. Formats as text (`positiveFormat`), rounding to steps and padding are missing.
- **Archives.** `Archiver.m` and `Unarchiver.m` write and read `NSKeyedArchiver`'s property lists, and
  `Coding.m` has the keys of each class of Foundation. The layout is that of archives from a Mac. An object
  that leads back to itself gets one that is not ready yet, as with Apple's. With secure coding
  the types of property lists may be inside an object without being named; Apple's warns about
  that, ours does not. Of `NSValue` only ranges can be archived, and `NSDecimalNumber`, character
  sets, requests, formatters except for ISO 8601 and byte counts, and predicates cannot. Values without a key
  (`encodeValueOfObjCType:at:`) and `NSArchiver` are missing.
- **Text with attributes.** `AttributedString.m` keeps the text, and where each run of equal attributes ends.
  All methods lead to the two basic ones, or four for text that can change, so that a program's own
  subclass needs only these. The names of attributes, drawing, and reading HTML or RTF belong to
  AppKit and UIKit, and are missing.
- **XML.** `XMLParser.m` is our own reader for XML 1.0. It reads the DTD inside a document for entities and
  default attributes, but never loads another file, also not with `shouldResolveExternalEntities`.
  It does not check a document against its DTD. The first mistake ends it, as Apple's page says.
  Prefixes that nobody declared are no mistake. A program without `parser:foundCDATA:` gets that text
  as characters. The encodings are UTF-8, UTF-16, UTF-32, Latin 1 and ASCII. Streams, and `NSXMLDocument`
  of macOS, are missing.
- **Process.** `NSProcessInfo` uses the same memory and CPU counts as `sysctl`, and says that the
  system is macOS 14.0 or iOS 17.0, as `os_system_version_get_current_version` does. Foundation
  calls the registered uncaught exception handler before reporting the exception.
- **Property lists.** Dictionaries can load from a file path or file URL. XML and binary
  property lists are read and written. The reader checks offsets and limits depth and size.
- **JSON.** `JSON.m` reads and writes what RFC 8259 allows, up to 512 levels deep, and passes every
  test of JSONTestSuite that has one right answer. Half a character (`"\ud800"`) is refused, as in
  Apple's open source. JSON5, a dictionary without brackets and streams are missing.
- **Settings.** `Defaults.m` has `NSUserDefaults` and `CFPreferences`. Each domain is a binary
  property list in `Library/Preferences` of the home folder, and domains are searched in the order
  of Apple's open source. There is no server for settings as on macOS (`cfprefsd`). A change is
  written a moment later, added to what the file has by then, and at the latest when the program
  exits. Two programs that write the same file at the same moment can lose a change. A program sees
  changes by others after `synchronize`. A URL that is not a file is kept
  as an archive. Observers hear only of changes made through `NSUserDefaults` itself.
- **Numbers.** `NSDecimalNumber` holds 38 digits and has no arithmetic yet.
- **Tasks.** `NSTask` starts programs with `posix_spawn`, in a process group of their own and with only the three standard
  descriptors, as swift-corelibs-foundation does. A thread for each task waits for its end. What macOS has in `/usr/bin`,
  such as `unzip`, must be installed on this computer. **Not there:** the quality of service and launch requirements.
- **Files.** Errors have the codes and sentences of macOS. `NSFileHandle` cannot wait in
  the background. The Finder's tags
  (`NSURLTagNamesKey`) are a property list in an extended attribute, as on macOS.
  `FileOperations.m` copies, moves, links and removes, with the delegate's say about each item. A
  copy keeps the mode, the times and extended attributes, but not the date of creation, which Linux
  cannot set. A move to another file system leaves the source when the delegate left something out.
  Files cannot be made immutable, and `replaceItemAtURL:` and the trash are missing. Of the
  properties of URLs those in `resource_value` (`URL.m`) are known.
- **Forwarding.** `Invocation.m` finds out from a method's types which registers and places on the
  stack its arguments have, by Arm's rules and Apple's changes to them. `NSInvocation` makes calls
  with that, and a message that an object does not understand becomes an invocation, unless the
  object has another target for it or never changed `forwardInvocation:`. Vectors (`simd`) have no
  type encoding and cannot be passed on. `Proxy.m` has `NSProxy`, the other root class.
- **Values by key.** `KeyValue.m` reads and sets values in the order of Apple's guide, also for
  numbers and structures, and has the operators of key paths. Sets and ordered sets have no
  changeable stand-in yet (`mutableSetValueForKey:`). `Observing.m` gives an observed object a class
  of its own (`NSKVONotifying_...`), whose setters all lead to one piece of assembler that tells the
  observers before and after. An observer that is gone is skipped, where Apple's crashes. Changes
  of sets (`willChangeValueForKey:withSetMutation:usingObjects:`) and `observationInfo` are missing.
- **Run loops.** `NSRunLoop` has timers, blocks and observers, each for some modes, and sleeps in
  `poll` until one is due. A pipe wakes it when another thread adds something. UIKit gives the
  main loop a descriptor for its events (`idunn_set_main_input`), so a program that runs the loop
  itself, as SDL does, gets them too. There are no ports or other input sources. `runMode:beforeDate:` also returns after a timer,
  which Apple's does not.
- **Notifications** go only to observers in the same process, at once. A block with an operation
  queue runs there, and whoever posts waits for it, as in swift-corelibs-foundation.
- **Operations** (`Operation.m`) run on dispatch queues. One lock guards the state of all of them, and no code
  of the program runs under it. A queue starts the first ready operation of the highest priority. Classes with
  an `isFinished` or `isReady` of their own are watched with key-value observing. Apple's pages disagree about
  cancelling an operation that is in no queue: here it finishes when it is started. The quality of service
  counts for a queue, but not for a single operation, and `threadPriority` is only kept. A queue has no
  `progress`.
- **Bundles.** `NSBundle` knows the folders of macOS (`Contents`, `Versions`) and the flat
  ones of iOS. It loads code with `dlopen` and never gives it up. Apple's frameworks that are in
  Idunn have a bundle under their usual path too, though there is no folder on the disk
  (`dlopen_preflight` tells which there are). It has no Info.plist, so no identifier. Languages come from
  `LC_ALL`, `LC_MESSAGES` or `LANG`, and then the bundle's own. Tables of strings must be
  property lists: the older text format is not read, and neither are variants for
  devices (`~ipad`).
- **Folders.** A Mac program uses the user's home folder. A program for iOS gets
  `~/.local/share/idunn/<its identifier>` (or the same in `XDG_DATA_HOME`) as its home, with
  `Documents`, `Library` and `tmp` in it. That keeps its files together, but it is no sandbox.
- **Map tables** (`NSMapTable`, in `Hash.m`) hold objects, strongly or weakly, and compare them with `isEqual:`
  or by address.
- **Not there:** pointers in map tables that are no objects,
  hosts with other letters than ASCII (IDNA) in `NSURLComponents`,
  streams that write, use sockets or report to a run loop (`Stream.m` only reads files and data),
  `CFStringTransform`, and Spotlight (`NSMetadataQuery`). CoreFoundation's functions take
  Mac Roman text only if it is ASCII. Its arrays and dictionaries hold only objects: made with other
  callbacks than `kCFType...CallBacks`, they are NULL. `CFDictionarySetValue` copies a key, where Apple's
  retains it, the greatest length of changeable text and data is not enforced, and letters change their case one
  for one (ß stays, where Apple makes SS) and the same way in every language.

### Connections to servers

`URLSession.m` has `NSURLSession` and the simple forms of `NSURLConnection`, `URLResponse.m` answers,
the cache and passwords, and `Cookies.m` cookies. `dataWithContentsOfURL:` and what is built on it load over
HTTP too. The host's libcurl (`libcurl.so.4`) moves the bytes, so the host's certificates, name servers and
proxies count.

- **Host.** `Source/HostTransfers.rs` answers `svc #0x57`. Each session of the guest has one host thread with a
  `curl_multi` handle. It puts what happens (headers, data, how much is sent, the end) into one list. A
  transfer stops reading while the guest has 1 MiB that it did not use yet. A forked child has none of these
  threads, so its requests fail.
- **Guest.** One thread takes the events and gives each to its task as a step. The steps of a task run one after
  the other. One that asks the delegate runs in the delegate's queue, and the next begins only when the
  delegate has answered. Events of a transfer that is not the task's current one do not count.
- **Rules.** Redirections, cookies, passwords and `file:` and `data:` addresses are Foundation's part.
  After 20 redirections a task fails; Apple does not document its number. A redirection to another host, port or
  scheme loses the `Authorization` and `Cookie` headers. Cookies follow RFC 6265.
- **Cookies that stay.** `sharedHTTPCookieStorage` and the storages for groups keep theirs in `Library/Cookies/<identifier>.plist`
  of the home folder until they expire; cookies for a session, and those of any other storage, end with the program. Apple
  does not document its own file. `PrivateList.m` writes this one and the passwords of Security: only the user can read it, but
  it is **not encrypted**. Changes lock the folder, and the file is replaced as a whole. A file that cannot be read stays as it is, and
  the cookies are then only in memory. Two running copies of a program add to one file, but see each other's cookies only
  when they start.
- **Errors** are those of `NSURLErrorDomain`, mostly as swift-corelibs-foundation gives them for libcurl's.
- **Tests.** `Tests/URLSession.rs` brings its own server on the loopback interface.
- **Not there:** a challenge for the server's certificate. The host checks certificates, but a program
  that only trusts its own ones (pinning) is never asked. Also WebSocket and stream tasks, `NSURLProtocol`, downloads that go on
  later, tasks that become downloads, `NSURLConnection` with a delegate, waiting for a connection, proxies in the settings of a session,
  and a choice of TLS versions. Background sessions
  end with the program. The cache is only in memory, and holds only what
  the program puts there. A body from a stream is read into memory first.

## Security.framework

`Source/Frameworks/Security/Security.m` provides the default random source through libSystem's
`CCRandomGenerateBytes`, which uses the host's `getrandom`. Each guest `getentropy` call
checks for errors and short reads before copying any bytes back.

- **Passwords.** `Keychain.m` has `SecItemAdd`, `SecItemCopyMatching`, `SecItemUpdate` and `SecItemDelete` for generic and
  internet passwords. Each program has its own, in `Library/Keychains/<identifier>.plist` of its home folder. Only the user can
  read that file, but it is **not encrypted**. `PrivateList.m` of Foundation writes it. A file that
  cannot be read is an error (`errSecIO`) and stays as it is. A query with something that is not here fails, because without
  it a query to delete could mean more passwords. **Not there:** certificates, keys and identities, references
  (`kSecReturnRef`, `kSecReturnPersistentRef`; `SecItemAdd` without a result type returns nothing, where macOS returns one),
  sharing between programs, `kSecAttrAccessControl`, and the older `SecKeychain` calls. When a password may be read
  (`kSecAttrAccessible`) is saved but not enforced.
- **Certificates.** `Trust.m` has `SecCertificate`, `SecPolicy` and `SecTrust`. The guest traps with `svc #0x58`, and
  `Source/HostCertificates.rs` checks the chain with the host's OpenSSL (`libcrypto`, version 3 or 4) against the
  roots that this computer trusts. `SSL_CERT_FILE` and `SSL_CERT_DIR` change these, as for other programs.
- **Rules** are those of Apple's published `SecPolicy.c`: a server's name must be among the alternative names, a
  star stands for one whole part of a name, and servers need RSA keys from 2048 bits on and no SHA-1. Results and
  error numbers follow `SecPolicyChecks.list`. Whatever cannot be checked is not trusted.
- **Stricter than Apple:** SHA-1 is refused for every policy, and a server's certificate that allows
  "any" use, but does not name servers, is refused.
- **Less strict:** Certificate Transparency is not asked for, and Apple's limit of 398 days for its own roots is
  825 days here, because the host does not say which roots a person added.
- **Not there:** revocation (a policy that insists on an answer fails), fetching missing issuers from the network,
  `SecKey`, keys of certificates, and Secure Transport (`SSLHandshake` and others).

## Network.framework

`Source/Frameworks/Network` tells a program whether the computer is connected, and how. It is a clean-room
implementation from Apple's public documentation.

- **A path** is satisfied if a default route leads out over an interface that works. The
  routes come from Linux's `/proc/net/route` and `/proc/net/ipv6_route`, best metric first, so
  every network manager works. Being connected to a router without internet counts as connected.
- **An interface's type** comes from `/sys/class/net`. A bridge or VLAN has the type of what it
  goes over. A tunnel is `other`.
- **A monitor** looks every two seconds on the program's queue, and calls the handler at first and
  then only after a change. A sandbox that hides `/proc/net` or `/sys` looks like no network.
- **Tests.** `Tests/Network.rs` makes a network of its own with `unshare` and takes its routes away.
- **Not there:** connections, listeners, browsers, endpoints, parameters and errors. A path never has
  endpoints. Linux has no Low Data Mode, so no path is constrained, and only cellular is expensive.

## AppTrackingTransparency.framework

`Source/Frameworks/AppTrackingTransparency` answers programs that ask whether they may track their user. For iOS
the answer is always "restricted", which Apple documents for devices where nobody can allow it: there is no
prompt, and the handler runs immediately. For macOS the status is always "not determined", also as documented.
**Not there:** the request with an additional button, new in iOS 27.2.

## Carbon.framework and CoreServices.framework

Only what programs need to read the keyboard layout is there: Carbon has the input sources (`InputSource.m`), and
CoreServices `UCKeyTranslate` (`KeyTranslate.c`). Games show the names of keys that way.

- **The layout.** `Source/HostKeyboard.rs` asks GTK what each key types: alone, with Shift, with Caps Lock, and on the
  third and fourth level of XKB, which AltGr reaches and which stand for Option. `Layout.m` makes Apple's `uchr` table
  of that, with a state for each key that adds an accent. Control gives control characters, and Command changes
  nothing. Num Lock does not count.
- **`UCKeyTranslate`** reads any `uchr`, also one that the program brings. Its tables are in `KeyLayout.h`.
- **Another layout.** `kTISNotifySelectedKeyboardInputSourceChanged` comes when the active layout changes, or when a
  window gets the keyboard and the keys type something else than before. The active layout is known since GTK 4.18;
  with an older one, it is that of the last key. `CFNotificationCenterGetDistributedCenter` only brings such news from
  Idunn: programs cannot reach each other through it.
- **Not there:** the list of input sources and choosing one; every property but the layout's data, so a program cannot
  learn its name or languages; the shapes of keyboards other than the American one (`KBGetLayoutType`), and the rest
  of both frameworks.

## WebKit.framework

`Source/Frameworks/WebKit` has a `WKWebView` that says who it is and shows nothing. Programs ask one for its
`userAgent` to use the same for their own requests; the text is that of WebKit's published source. A page fails to load
with "not connected to the Internet", so a program shows its own message. **Not there:** a browser, and with it scripts,
cookies and everything else.

## AuthenticationServices.framework

`Source/Frameworks/AuthenticationServices` answers programs that offer to sign in with an Apple account, a saved password or a
web page. There is no account, so an attempt always fails: the controller's delegate hears of `ASAuthorizationErrorFailed`
on the main queue, an Apple ID is never found, and a web session does not start. **Not there:** the button
(`ASAuthorizationAppleIDButton`), passkeys, single sign-on, credential providers, and the classes of a successful attempt.

## Bragi

Bragi is our Metal: `Metal.framework` for the guest, and a half on the host that draws with
Vulkan. [Indium](https://github.com/darlinghq/indium) (0BSD, `External/indium/`) does the hard
part there: it turns Apple's compiled shaders into SPIR-V and Metal's commands into Vulkan's.

- **In the guest** (`Source/Frameworks/Bragi/`) are the Objective-C classes. `Metal.h` declares what is there,
  from Apple's documentation. Descriptors keep their numbers in the structure that goes to the
  host.
- **On the host** (`Source/Frameworks/Bragi/Host/`) is a thin layer of C++ over Indium. It catches every
  exception, because none may get into Rust. Metal's own way to report an error is used if it
  has one, and otherwise the message goes to standard error.
- **Between them** is the bridge below, with `svc #0x50` and the list `Bridge.def`.
  `Structures.h` has what both sides hand over. An object of the host is a pointer that the
  guest never looks behind, and it is released with the guest's object.
- **Memory.** A buffer is memory of the guest, and Vulkan imports the same pages
  (`VK_EXT_external_memory_host`). A driver that cannot do that gets copies. Indium says when the
  GPU no longer needs the pages, and only then are they unmapped or given back to the program.
  Private buffers and textures live only on the host.
- **Heaps.** A private heap is one of Indium's. A shared one, which only programs for iOS get, is
  in the guest (`Heap.m`), because its buffers must be the program's own memory. If it chooses the
  places itself, each buffer has its own memory and the heap only counts. If the program does, the
  heap is one piece, and buffers can overlap. Textures of a shared heap never do.
- **The device** is the computer's graphics card in both cases, but what it says about itself depends
  on the program. For macOS it is a Mac's card without an Apple GPU (family Mac 2). Programs for iOS
  expect one of Apple's, and Unity crashes without: they get family Apple 3, an A9. Tile shaders, which
  are not there, come with Apple 4. New textures are then shared instead of managed, as Apple documents.
- **Shaders as text.** Engines such as Unity bring Metal source and compile it at run time
  (`newLibraryWithSource:`). Indium only takes compiled shaders, so `Source/Frameworks/Bragi/Host/Compiler/` turns the
  text into SPIR-V in the form that Indium makes itself: `Tokens.cpp` has the preprocessor, `Parser.cpp` the
  tree, and `Compiler.cpp` the meaning. It follows Apple's Metal Shading Language Specification 4.1. Every function
  is compiled once when the library is made, so that errors come then, and again when a program asks
  for it, because function constants can decide which color a value goes to. What it does not know is
  an error with the line and column. Compute functions can write to buffers and to 2D, 2D array and 3D textures. Vulkan
  only starts whole threadgroups, so threads outside of the grid end at once, and a write to an sRGB texture encodes the
  color in the shader. **Not there:** `threadgroup` memory, barriers, atomics, SIMD and quad groups, writes from vertex and
  fragment functions, writes to any level of a texture but the first, argument buffers,
  tessellation, reading the color that is there already, several samples and layers, `gather`, 64-bit numbers, and
  many functions for whole numbers. It lets a vector become one of another type on its own, which Metal refuses. A fragment
  ends at `discard_fragment`, so derivatives beside it can be wrong. Vectors of small numbers have 32 bits
  while it calculates, and so does `half`.
- **ASTC.** iPhone games compress nearly all of their textures this way. Few desktop cards can read it, and
  Indium does not know it. `Astc.cpp`, from bifrost-emu, unpacks the blocks when a program writes them, and Vulkan
  gets plain RGBA with 8 bits for each color. That takes 4 times the memory of blocks of 4 x 4 pixels, 9 times that
  of 6 x 6 and 36 times that of 12 x 12, but any part of a texture can be written, on every card. The guest's
  half still says ASTC. **Not there:** reading such a texture back, copies between one and a buffer,
  and the HDR formats. The first two write a message.
- **Waiting.** `waitUntilCompleted` waits for a descriptor that the host makes readable, so
  signals and the end of the process still come through. Handlers run in a thread of the guest,
  one for each queue that has any.
- **Building.** `Tools/Build.rs` builds Indium with CMake into `libbragi.a`. If CMake, LLVM or the
  Vulkan headers are missing, Idunn is built without the host's half and says so when a program
  uses Metal. Vulkan and LLVM are opened at run time, and LLVM must have the major version from
  the build. A computer without a Vulkan driver has no Metal device.
- **Caches.** Indium keeps translated shaders in `~/.cache/org.darlinghq.indium`.
  `INDIUM_PIPELINE_CACHE_DIR=off` turns that off.
- **Tests** use only Mesa's software driver (lavapipe) and are skipped without it. Their compiled shaders
  are from Indium's tests, and `Fixtures/Source.metal` is our own source.
- **Windows** are the work of QuartzCore, AppKit and UIKit, below.
- **Not there:** reflection, memoryless textures in heaps, events, fences, argument buffers, indirect command buffers,
  tessellation, counters, and GPU times. A command buffer never reports an error. The
  families Mac 2 and Apple 3 have more than this, such as tessellation. Indium cannot translate every
  shader: of SDL3's seven libraries it refuses the one for 2D drawing.

## AppKit

`Source/Frameworks/AppKit/` is a small part of Apple's AppKit: an application with its event loop, windows,
views, events of mouse and keyboard, a few controls, nib files, and menus that only answer to their keys. It is a clean-room
implementation. Its sources are Apple's public documentation, the names that programs import, and
our own tests, and never Apple's code or that of GNUstep, Cocotron or Darling. `AppKit.h` declares
what is there. Cocoa only leads to AppKit and Foundation.

- **On the host** `Source/HostWindow.rs` makes the windows with GTK 4 (4.8 or newer), which it opens
  at the first use. GTK has a thread of its own. Calls of the guest become jobs for it, and what
  happens to a window goes into a queue of events. The thread stops drawing before the process
  ends, because exit handlers free what it draws with.
- **The event loop** is Foundation's run loop, which also waits for a descriptor that can be read
  while there are events. Timers and blocks run in between.
- **Pictures.** `Source/Frameworks/QuartzCore/` has `CAMetalLayer`. To present a drawable, the GPU copies it
  into a texture whose memory GTK can use too (a DMA-BUF, `Source/Frameworks/Bragi/Host/Picture.cpp`), and GTK stretches it
  to the size of the window. The processor touches no pixels. GTK keeps such a texture until its own work for the
  GPU is done, and only then the layer draws into it again. The rows are linear, because Indium imports
  nothing else. `Picture.cpp` needs headers of Indium that are not public, so look at it when Indium is
  updated. If this cannot work, the GPU copies into a buffer, and the bytes go to GTK: before GTK
  4.14, with GTK's software renderer (unless Vulkan is software too), with several graphics cards, since
  nothing tells which one GTK uses, and for the first pictures, until GTK knows how it draws. A window
  takes two pictures that it has not drawn yet. Then `nextDrawable` waits, at most a second, and
  returns nil if the window does not draw, for example because it is hidden.
- **Sizes.** GTK's size of a window includes the header bar and the theme's borders. After the
  first layout the host corrects it, so a program can see another size for a moment.
- **Places.** On Wayland a program cannot know or choose where its windows are. The origin of a
  frame is only what the program set.
- **Keys** have the codes of macOS by their place on the keyboard. The Super key is Command. `interpretKeyEvents:`
  has a table of what keys do in text.
- **Text.** `NSTextView` (`Text.m`) keeps text, a selection and marked text, and tells its delegate, for programs
  that only type into it. It shows nothing. Control with A, C, V or X works there like Command, as on other desktops, but
  only if it changes something, because games use these keys too.
- **The clipboard** (`NSPasteboard`) is the desktop's for text. Other types stay inside of the program. If another
  program does not give its text within a second, there is none.
- **Tests** run on a display that nobody sees, Xvfb or GTK's `gtk4-broadwayd`, and draw with
  software only. They are skipped if one of these is missing.
- **Drawing.** Every view has a layer that shows it, and `layer` only gives a program the ones that it
  asked for or brought. What `drawRect:` draws stays in the layer until the view needs it again. The window draws all layers
  into one picture after the event in which something changed, and for each frame while an animation runs. A
  Metal layer has the whole window for itself, and then nothing else in it is drawn.
- **Canvas.** `Source/Frameworks/CoreGraphics/Canvas.m` draws shapes, pictures and text, and `Source/HostDrawing.rs`
  answers its `svc #0x59` with the host's Cairo and Pango. Programs do not see it. `CGContext` can be built on it. A
  `CGColorRef` leads to the `IdunnColor` there.
- **Layers** (`Source/Frameworks/QuartzCore/Layer.m`) have a background, round corners, a clip, opacity and what a view drew.
  `CABasicAnimation` moves `position.x`, `position.y` and `opacity`. Other key paths do nothing, and a changed
  property is never animated on its own.
- **Nib files.** `Nib.m` reads files with a keyed archive: a file, or `keyedobjects.nib` in a folder. Apple describes the steps
  ("Nib Files" in the Resource Programming Guide) but not the archive. Its keys and packed numbers are those in
  files of programs, as viraptor/ibtool (MIT) explains them. Classes such as `NSWindowTemplate` are not
  in the program: the file's names lead to classes of `Nib.m`, which put the real object in their
  place. For a class that nobody has, the nearest one above it steps in, or nothing, and a message names it.
- **Controls** leave what they show to a cell, as in Apple's AppKit. Their look and the numbers of the system's colors are our own.
  A box without a border is filled, although Apple's page wants a line for that, because Roblox's
  installer has one.
- **Icons.** `Source/Frameworks/CoreGraphics/Icon.m` finds the program's icon: a PNG file in the `.icns` file of a Mac
  program, or beside the program for iOS, in the form that Xcode gives it (a chunk `CgBI`). All windows show it in their titlebar, which a Mac's
  windows do not, and the desktop gets it for its list of windows. `applicationIconImage` changes it. Icons that are
  only in `Assets.car`, or in an `.icns` file as JPEG 2000 or in the older forms, are not read.
- **Cursors** (`Cursor.m`) are the desktop's own pointers, by their CSS names, or a program's picture of up to 256 by
  256 pixels, one for each point. The key window looks for a view's cursor rectangle at every move of the mouse. All
  windows show the same cursor. An `NSBitmapImageRep` takes gray or RGB with 8 bits for each sample in one plane.
- **Holding the pointer.** Games turn a camera with the mouse while the pointer stays
  (`CGAssociateMouseAndMouseCursorPosition`). GTK 4 cannot do that, so `Source/HostPointer.rs` asks the desktop below it: on
  Wayland with the protocols `pointer-constraints-unstable-v1` and `relative-pointer-unstable-v1`, and on X11 by putting the
  pointer back after every movement. Events then keep their place, and `deltaX` and `deltaY` say how far the mouse moved.
  Movements that wait for the program are added up. The pointer is free while another window has the keys.
  `CGWarpMouseCursorPosition` works on X11. On Wayland no program may move the pointer, so it only sets where a held one
  shows up again, and is an error otherwise. The calls are in CoreGraphics, and AppKit gives it what they need (`Input.h`).
- **Keys that are down.** `CGEventSourceKeyState` tells at once, also before the event for a key. A key that is down when
  the window loses the keyboard counts as released, because Linux does not tell what happens to it then.
- **Alerts** are dialogs of the host. The text of an `NSTextView` in one is added to the message, and other accessory
  views are left out.
- **Not there:** nib files in the newer format `NIBArchive`; in nib files layout
  constraints (views stay where the file has them), bindings and sounds; storyboards; `CGContext`, `NSGraphicsContext`,
  `NSBezierPath` and CoreText; `NSTextField` and all controls but `NSButton`, `NSImageView` and `NSBox`; buttons with a state
  that changes, keys for buttons, and titles of boxes; picture files other than PNG, those in `Assets.car`, and the contents of layers
  that a program sets; drawing outside of a view's bounds; panels that hide with the program; color spaces other than sRGB; menus on
  the screen, cursors that follow a tracking area (`cursorUpdate:`), pictures and files on the clipboard, dragging files, input
  methods and dead keys, more than one Metal layer in a window, and pixel formats other
  than BGRA with 8 bits. `contentsScale` stays 1 until the program sets it.

## UIKit

`Source/Frameworks/UIKit/` is a small part of Apple's UIKit, for programs made for iPhone and iPad: the
application and its delegate, windows, views, view controllers, touches, keys, a text field without
looks, and alerts. It is a clean-room implementation under the same rules as AppKit, and `UIKit.h`
declares what is there. DevilutionX, which uses SDL2, and Subway Surfers, which uses Unity, can be played with it.

- **The screen** is one window of the host, and all windows of the program lie in it. It is made by
  the same `Source/HostWindow.rs` as AppKit's, through `Source/Frameworks/AppKit/HostWindow.h`. The program is
  told of an iPad with 1024 by 768 points if it knows iPads, and otherwise of an iPhone with
  844 by 390. It lies on its side if Info.plist allows that, and never turns. On a small desktop
  the window is smaller, and the picture and the places of touches are scaled.
- **Events** come from the main run loop, in every common mode, and not only from
  `UIApplicationMain`. SDL runs a game's whole `main` in one call from that loop.
- **The mouse** is a finger. If Info.plist has `UIApplicationSupportsIndirectInputEvents`, it is a
  pointer with buttons, and `UIPointerInteraction` can hide it. It is never more than one touch.
- **Keys** are presses with the codes of the USB standard. The first responder also gets the text.
  As with a real keyboard, no keyboard shows on the screen.
- **Keys as touches.** With `--touch-keys`, or if the program has Apple's file
  `com.apple.uikit.inputalternatives.plist` with `defaultEnablement`, an arrow key swipes from the middle of the
  window and the space bar taps there, as Apple's Touch Alternatives do on a Mac. The program does not get
  these keys then, unless a text field is active. Swipes wait for each other, so quick presses are not lost.
  The option reaches UIKit as `IDUNN_TOUCH_KEYS` in the environment. How far and how fast a swipe goes is our
  choice. **Not there:** the other alternatives, such as tilting.
- **Alerts** are dialogs of the host. Closing one is the cancel button.
- **Closing the window** hides it and tells the program that it goes to the background. The program goes on
  until its background tasks have ended, for one second at least and about 30 at most. Then the expiration
  handlers are called, and it ends without its exit handlers. One that hangs is stopped 5 seconds later. Until
  the end it holds a lock (`flock`) on its folder, and a new start of the same program waits for that, so that
  two do not write the same files. The 30 seconds are from Apple's engineers, the others are our choice. As on iOS,
  `applicationWillTerminate:` is only called if Info.plist has `UIApplicationExitsOnSuspend`. Such a program
  gets no background tasks, and ends at once. **Not there:** `performExpiringActivityWithReason:usingBlock:`,
  and display links do not pause in the background.
- **The vendor's identifier** (`identifierForVendor`) is random, and the same for all programs whose
  bundle identifiers differ only in the last part. It is kept in the folder `Vendors` next to those
  of the programs.
- **Layout.** Anchors make constraints (`NSLayoutConstraint`, which is Foundation's) that set two sides
  equal, with a constant. A view solves those of its subviews together, as linear equations. Of
  constraints that contradict each other the first one counts, and what they leave open stays as it is.
  **Not there:** inequalities, multipliers, priorities, layout guides such as the safe area, and
  sizes that come from a view's content.
- **Fonts** (`UIFont`) only keep a size and a weight.
- **Layers.** `CADisplayLink` is a timer with the screen's rate, also the one that an `NSView` gives. It does not stop while the view is hidden. Of `Source/Frameworks/CoreGraphics/`, UIKit
  only uses the arithmetic with rectangles and transforms.
- **Tests** are like AppKit's. With Xvfb and `xdotool` they also click and type.
- **Not there:** drawing of any view except a Metal layer (`drawRect:`, colors, text, pictures),
  controls, scrolling and the mouse wheel, gestures, several fingers, storyboards and nib files
  (asking for one throws an exception), scenes, animations, turning the device, opening links, and
  the computer's clipboard. `UIPasteboard` only keeps text inside the program. OpenGL ES and game
  controllers are other libraries, and missing.

## Sound

`Source/Frameworks/AudioToolbox/` has Apple's audio queues and one audio unit, and `Source/Frameworks/AVFAudio/` the audio session of an iOS
program, which AVFoundation leads to. Both are clean-room implementations like AppKit.

- **Playing.** Each queue has a thread, which hands its buffers to the host's SDL2 in pieces of
  about a fiftieth of a second. SDL2 converts the sound and mixes it with that of others. The way
  there is the bridge of the guest's own SDL2, so there is nothing new on the host.
- **Audio units.** `Unit.m` has only RemoteIO, which game engines such as Unity use. Its thread calls
  the program for more sound whenever fewer than three pieces wait in the host's queue. This rule is
  from bifrost-emu. The channels can lie apart or side by side. Asking for the microphone is an error.
- **Giving back.** The program gets a buffer back in the run loop that it chose, or in the queue's
  thread. Such a run loop waits even if it has nothing else (`idunn_hold_run_loop`).
- **Without a sound device** the time goes by as if there was one, so programs do not hang.
- **Tests** let SDL2 write the sound into a file, and look for every sample in it.
- **Not there:** recording, compressed sound, planar channels in queues, start times, pan and pitch,
  other audio units, `AVAudioEngine`, players for files, and system sounds. The session keeps what
  a program sets, but nothing ever interrupts it. It always says that the sound goes to the
  built-in speaker, as the host does not tell.

## Bridges

`Source/HostBridge.rs` passes calls from a guest library to functions of the host. Bragi, AppKit, UIKit and
SDL2 use it. Both sides read a list with one line for each function, which gives it a number and
says what its arguments are: up to six integers and pointers, never floating-point numbers.

- What a pointer leads to is copied, so the host never sees a guest address. Big data can go
  without a copy (`source`, `target`). The memory stays mapped during the call.
- A function that would wait returns a descriptor instead (`-> ready`), and the bridge waits for it.
  After a signal the guest makes the call again. `-> ready:1000` waits for a second at most.
- The guest has its own numbers for descriptors. `-> descriptor` puts one of the host into the
  guest's table and returns its number there.

## zlib

`Source/Libraries/Zlib/` is our `/usr/lib/libz.1.dylib`. The host's zlib does the work, for its
speed and because it treats damaged data as programs expect.

- **Streams.** The guest traps with `svc #0x4f` and a number from `Calls.def`. A stream
  lives in `Source/HostZlib.rs`, and the program's `z_stream` leads to its number.
  Each stream has its own lock, so threads can compress at the same time.
- **Copies.** Input goes to the host in parts of 64 KiB, because a program can offer
  all of its input with every call. Only the last part gets the program's flush value.
- **Files.** The `gz` functions (`File.c`) run in the guest, on top of streams.
- **Different from macOS.** Compressed bytes can differ, as between any two versions of
  zlib. With zlib-ng they can even differ between runs of a program with threads.
  `compressBound` allows more, for zlib-ng. A program's `zalloc` gets only our small part
  of a stream.
- **Not there:** gzip headers (`deflateSetHeader`, `inflateGetHeader`) and a few
  undocumented functions. `inflateBack` reads the header-less format only, as in zlib.
- `libz.so.1` is opened at the first call. Without it, only programs that call zlib stop.
  `Source/HostLibrary.rs` opens it, and SDL2 too.

## SQLite

`/usr/lib/libsqlite3.dylib` is SQLite itself, built for the guest. Many Mac and iOS apps keep
their data in it.

- **Source.** `External/sqlite/` has `sqlite3.c` and `sqlite3.h` of the official
  `sqlite-amalgamation-3550000.zip` (3.55.0), unchanged. To update, check the new file against the SHA3
  sum on SQLite's download page and replace both.
- **Settings.** `Source/Libraries/Sqlite/Config.h` turns on most features that
  `PRAGMA compile_options` lists on iOS 11: full-text search, R-trees, sessions, snapshots and
  others. The list is the newest we found, and a developer published it, not Apple. `Include/` has the
  headers of macOS that only SQLite needs; the rest are those in `LibCxx/Include/`.
- **Which one runs.** Idunn's own libraries come first, so a `libsqlite3.dylib` that the user
  put in `~/.local/share/idunn/Libraries` is not used.
- **Locks.** SQLite uses `fcntl` locks, also between a program in Idunn and one on the host.
- **Tests.** `Tests/Sqlite.rs`. SQLite's own `speedtest1.c --verify` and `threadtest3.c` can be built
  for the guest too.
- **Not there:** Apple's own additions; `ORDER BY` and `LIMIT` in `UPDATE` and `DELETE`, which
  the one-file source cannot have; and extensions loaded from files, which Apple turns off too. Not
  set, though the list has them: the sizes of caches, logs and mapped memory, the locks for file
  servers, `DEFAULT_WAL_SYNCHRONOUS=1`, `DEFAULT_CKPTFULLFSYNC`, `OMIT_AUTORESET`,
  `BUG_COMPATIBLE_20160819`, `ENABLE_UNKNOWN_SQL_FUNCTION`, `ENABLE_SQLLOG` and
  `HAS_CODEC_RESTRICTED`.

## ncurses

`Source/Libraries/Curses/` is our own libncurses (`/usr/lib/libncurses.5.4.dylib`), with terminfo and
termcap. It runs in the guest and needs nothing from the host but the files that describe
terminals. The host's library could not stand behind it, because programs look into the
structures of macOS's version and pass functions to it.

- **Descriptions.** `Terminfo.c` reads terminfo files with 16-bit and 32-bit numbers and
  extended names. `Parameters.c` has the stack language in their texts. The names, their
  order and the codes of keys are in `Capabilities.def`.
- **Windows.** Each place holds a character with what combines with it, attributes and a
  color pair. Subwindows use the cells of their parent. `cchar_t` and `chtype` of the
  program are converted at the border.
- **Updates.** `current` is what the terminal shows, and `wanted` what it should show.
  `doupdate` writes the cells that differ and erases ends of lines in one piece. It never
  moves lines on the terminal.
- **Text.** The terminal takes UTF-8 if `LC_ALL`, `LC_CTYPE` or `LANG` say so, whether or
  not the program called `setlocale`. `Widths.def` has the characters that take no column
  or two.
- **Two versions.** macOS 15 has a second set of functions with `$NCURSES60` in their names,
  for larger `cchar_t` and other bits of the mouse. Where that makes no difference, both
  names lead to the same function.
- **Like macOS.** `wbkgd` keeps the color that a cell has of its own. Newer ncurses
  versions sometimes replace it.
- **Not there:** soft labels, `ripoffline`, `filter`, saving windows and screens, and the
  libraries panel, menu and form.

## libedit

`Source/Libraries/Edit/` is our own libedit (`/usr/lib/libedit.3.dylib`), which macOS also has in the
place of GNU readline. `Editor.c` edits one line with the keys of emacs and shows it with a few
capabilities from ncurses. On top of it are readline's interface (`Readline.c`) and editline's
own (`EditLine.c`), and `History.c` has the old lines and their files.

- **Signals.** While a line is read, a signal first brings the terminal back and then does
  what the program or the system wants. After Ctrl-Z a shell can take the terminal before the
  editor has done so, and then its settings stay the shell's.
- **Without a terminal** no prompt is shown, as in editline.
- **Different from macOS.** The search with Ctrl-R looks like GNU readline's.
- **Not there:** the keys of vi, `~/.inputrc`, the prompt on the right, `tok_*`, the functions
  with wide characters, and most commands of `bind`.

## SDL2

Many Mac games use SDL2 for their window, input and sound. The real macOS
library needs Cocoa and Metal, so the loader replaces `libSDL2-2.0.0.dylib` and
`libSDL2_mixer-2.0.0.dylib` with ours, whatever folder the program names.
`Tools/Build.rs` builds them like libSystem, from `Source/Libraries/Sdl2/` and
`Source/Libraries/Sdl2Mixer/`.

- **In the guest.** Surfaces, sound mixing and conversion, and locked texture
  pixels, because programs read those structures directly.
- **On the host.** Windows, renderers, textures, events, controllers and sound
  output. The guest library calls the host's SDL2 through a bridge, with
  `svc #0x4d` and the list `Source/Libraries/Sdl2/Bridge.def`. `Source/HostSdl.rs` opens
  `libSDL2-2.0.so.0` at the first call; other programs do not need it.
- **Adding a function** takes a line in `Bridge.def` and a C function in
  `Source/Libraries/Sdl2/`.
- **Sound.** Each sound device has a guest thread, as in SDL2, that calls the
  program's sound function and queues the result on the host. It keeps up to
  two buffers queued, and `SDL_LockAudioDevice` keeps it out of the function.
- **Threads.** `Source/Libraries/Sdl2/Thread.c` has SDL2's threads, locks and atomic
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

`Source/Syscalls.rs` implements descriptors, reading and writing, and memory.
`Source/Sockets.rs` has [sockets](#sockets), `Source/FileCalls.rs` has names, attributes, `fcntl`, locks, `poll` and the
calls with an offset or several buffers, and `Source/SystemInfo.rs` has the
process's identity, limits and `sysctl`. The ARM64 return rule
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
`O_WRONLY`, `O_RDWR`), `O_NONBLOCK`, `O_APPEND`, `O_SYNC`, `O_CREAT`, `O_TRUNC`,
`O_EXCL`, `O_NOFOLLOW`, `O_NOCTTY`, `O_DIRECTORY`, `O_SEARCH`, and `O_CLOEXEC`,
which is only remembered, because there is no `exec`. As in xnu `open1`,
`O_TRUNC` also truncates with `O_RDONLY`, `O_CREAT` works with `O_RDONLY`, and
`O_APPEND | O_TRUNC` truncates first and then appends. Other flags return
`EINVAL`. As in xnu `open1`, the flags are checked first, then the call takes
a descriptor, and only then reads the path, so `EMFILE` never creates or
truncates a file. The sticky bit of the create mode is cleared. Paths are read
up to Darwin's `PATH_MAX` (1024 bytes), and the free descriptor limit is
`MIN(RLIMIT_NOFILE soft limit, maxfilesperproc)`, with `maxfilesperproc` at
Darwin's `OPEN_MAX` (10240), as in xnu `proc_limitgetcur_nofile`. The soft limit
starts as the host's, and `setrlimit` changes it.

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

`fcntl` knows `F_DUPFD`, `F_DUPFD_CLOEXEC`, the descriptor and status flags, the
record locks `F_GETLK`, `F_SETLK` and `F_SETLKW`, `F_GETPATH`, and
`F_FULLFSYNC`. `F_NOCACHE`, `F_RDAHEAD` and `F_RDADVISE` succeed without an effect,
and others fail with `EINVAL`. `O_NONBLOCK` on a standard stream or file is set
on the host's open file, so as on macOS other programs with the same terminal
see it too.

`openat` (463), `renameat` (465) to `mkdirat` (475) and `renameatx_np` (488) take a
folder's descriptor. `path_at` turns the descriptor and the path into
`/proc/self/fd/<number>/<path>`, which Linux resolves from the open folder, whatever its
name is by now. The rest is the same code as for whole paths. Each call accepts the
flags that xnu accepts for it, except those listed under the limits.

`select` (93) and `pselect` (394) use the host's `poll`. `pselect` keeps the old signal mask
like `sigsuspend`: if a signal ends the wait, it counts again after the handler.

`Source/Terminal.rs` has the requests of `ioctl` (54) for terminals: settings, the group in
the foreground, the window's size, waiting for output, and the pseudo-terminals. Flags,
characters and speeds have other numbers and places on Linux (`termios2`), and what Linux
does not have (`VDSUSP`, `VSTATUS`) reads as disabled. A program in the background that
changes a terminal or reads from it is stopped by the host, unless it handles or blocks
SIGTTOU or SIGTTIN, which only Idunn knows. A read follows `VMIN` and `VTIME`, which the
host's `poll` does not. Paths such as `terminfo/78/xterm` lead to `terminfo/x/xterm`, and
`TERMINFO_DIRS` tells programs with their own ncurses where the host has these files.

`flock` (131) and `F_SETLKW` try again every 5 ms while they wait, so signals and other
threads go on.

`setattrlist`, `fsetattrlist` and `setattrlistat` (524) set only the access and modification time,
which is what `futimens` and `utimensat` need.

`statfs64` (345) and `fstatfs64` (346) give the sizes of the host's file system. They call
every file system `apfs`, because programs choose by that name how to lock files.

`Source/ExtendedAttributes.rs` has `getxattr` (234) to `flistxattr` (241). Linux lets
programs choose names only in its `user.` space, so the Mac attribute `a` is
`user.a` on the host, and attributes outside of that space are not shown. The host
decides what fits: ext4 usually has room for about 4 KiB per file, and some file
systems have no attributes, which gives `ENOTSUP`. `XATTR_NOFOLLOW_ANY` and
`XATTR_RESOLVE_BENEATH` fail with `EINVAL`, because nothing checks them here.

`sysctl` and `sysctlbyname` describe an M1 with macOS 14.0 and the host's CPU
count, memory and name. An unknown name fails with `ENOENT`, and nothing can be
set. `setrlimit` passes the limits on CPU time, file size and core files to the
host. Limits on memory are checked but have no effect, because they would also
hit FrostJIT.

`host_statistics`, `host_statistics64` and the `TASK_VM_INFO` of `task_info` give the memory of
the computer and of the program, from `/proc/meminfo` and `/proc/self/status`. Programs that find no
free memory there throw away what they could keep. Free, active and inactive memory and files in memory are Linux's own
numbers, and wired memory is the rest. The counters of events, the ledgers after revision 1 of `TASK_VM_INFO`, and the
other kinds, such as the load of the CPUs, are missing.

Numeric `sysctl` queries under `KERN_PROC` see only the running guest.
`KERN_PROC_ALL` lists it, and the PID, process group, effective UID and real
UID filters return either that record or an empty result. The 648-byte arm64
`kinfo_proc` includes the guest executable name, process and parent IDs,
process group and basic credentials. It reports a running 64-bit process with
no guest debugger or controlling terminal. Accounting, kernel pointers and
other unsupported fields are zero. As in xnu's `sysctl_prochandle`, a size
probe allows for five extra records. A short buffer gets no partial record
and the call fails with `ENOMEM`.

`stat` (188), `lstat` (190) and `fstat` (189) fill xnu's `user64_stat` layout (120 bytes).
`stat64` (338), `lstat64` (340) and `fstat64` (339) fill `user64_stat64` (144 bytes), which is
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

### Sockets

`Source/Sockets.rs` puts sockets on the host's. Addresses, flags, options and control messages
have other numbers or layouts on macOS, which tables there translate, as xnu's
`uipc_syscalls.c` and `uipc_socket.c` have them.

- **Waiting.** The host's socket has the program's `O_NONBLOCK` and time limits, because
  processes can share it. Each call to the host returns at once (`MSG_DONTWAIT`), and Idunn waits in
  `Guest::poll`, where signals and the end of the process interrupt it. `accept` and `connect` have no
  such flag, so for that one call the host's time limit is one tick.
- **Differences to Linux** that programs see: a new socket of `accept` has `O_NONBLOCK` and
  `SO_NOSIGPIPE` like the listening one, `connect` returns `EINTR` even with `SA_RESTART`, an
  option that is on reads as its own number, and `sendto` with an address fails on a connected socket.
- **Options without a match.** Linux has no `SO_NOSIGPIPE`, so the socket here keeps it. A
  program that inherits the socket by `exec` starts without it.
- **Files through sockets.** `SCM_RIGHTS` sends the host's descriptors, and what comes out gets a
  number of the guest. Descriptors that do not fit are closed, with `MSG_CTRUNC`.
- **Fork.** Locks of sockets are held under `SOCKET_LOCKS`, which a fork takes alone.

## Layout

- `Source/` holds the Rust library and the `idunn` command.
- `Source/Frameworks/` holds the guest's frameworks, one folder for each. `Bragi/` is Metal, and
  `Bragi/Host/` in it is C++ for the host.
- `Source/Libraries/` holds the guest's other libraries, such as `LibSystem/` and `Zlib/`.
- `Tests/` holds integration tests and a small Mach-O fixture builder.
- `Fixtures/` holds source for real Mach-O test programs built with
  `clang` and `ld64.lld`. `Fixtures/Dynamic/` is one program with its
  libraries.
- `Source/Libraries/Swift/` has headers for building Swift's libraries, and `Tools/Swift.sh` does that.
- `Tools/Build.rs` builds the guest's libraries, and `libfrostjit.a` from the
  submodule, which it links.
  It always uses FrostJIT's release profile and ignores an exported
  `CXXFLAGS`, which would replace the flags FrostJIT's Makefile needs.
- `External/frostjit/` is the FrostJIT submodule. The build uses its
  standalone CPU library and the C API in `Include/FrostJIT/frost_cpu.h`.
- `External/indium/` is the Indium submodule, for Bragi.
- `External/libcxx/`, `External/libcxxabi/` and `External/llvm-libc/` are LLVM's C++ library.
- `External/sqlite/` is SQLite's source, a copy and not a submodule.
- `Docs/` holds design notes and the README's pictures.

Top-level folder names use TitleCase.

## Current limits

- Only `MH_EXECUTE` files with ARM64 code and an `LC_MAIN` command run, also as a part of a universal file.
- The only macOS libraries are libSystem, libobjc, the C++ library, zlib, SQLite, ncurses, libedit, a small Foundation with CFNetwork's sessions, and parts of Metal,
  AudioToolbox, AVFAudio, CoreGraphics, QuartzCore, AppKit, UIKit, WebKit, Carbon, CoreServices, Security, Network, AppTrackingTransparency and AuthenticationServices. Most of
  libSystem is missing:
  wide characters beyond ASCII and other locales. libiconv is there, because Rust programs name it, but it converts nothing.
  A program that needs a missing function stops before it starts, with the
  function's name.
- Threads cannot be cancelled, and priorities have no effect.
  `CLOCK_THREAD_CPUTIME_ID` is missing.
- A thread that writes to a full FIFO at the same time as another one, or that
  reads a FIFO or device together with another one, can delay the end of the
  process until its call returns. So can one inside a host SDL2 call.
- SDL2 has threads, the functions that Chocolate Doom needs and few more. Missing
  are OpenGL, Metal, window surfaces, recording, alpha blending and color
  keys between surfaces, and formats other than 8-bit with a palette and
  32-bit. Dropped files are not reported, and `SDL_TLSSet` takes no destructor.
  SDL2_mixer plays no music files.
- `ioctl` knows terminals and what `sys/filio.h` has for every descriptor: `FIOCLEX`,
  `FIONCLEX`, `FIONREAD` and `FIONBIO`. A program in the background that handles SIGTTOU
  and writes to a terminal with `tostop` hangs. A read with `VMIN` above 1 can wait for the
  rest without noticing signals.
- A Mac program can start others, but a Linux program, such as the shell, can start Mac
  programs by their path only if the kernel knows Idunn (`binfmt_misc`, see the README).
  Such a program gets neither `--allow-missing` nor `--stub-missing`. A program started with
  SIGPIPE ignored does not know that.
- `waitid`, starting a program suspended, and SDL2 in a forked child are missing.
- arm64e pointer formats, resolver functions, `-init` functions
  (`LC_ROUTINES_64`) and lazily loaded libraries are rejected. Old-style
  termination functions (`__mod_term_func`) are ignored.
- Start functions do not get dyld's fifth argument, `ProgramVars`.
- `dlclose` never unloads a library.
- Segments whose file size is larger than their memory size are rejected,
  using the same rule as dyld.
- Any other Darwin system call stops the program with an error from the runner.
  Missing are `connectx`, `sendfile` and sockets other than TCP, UDP, raw IP and Unix ones. Calls that take a
  folder's descriptor reject the flags that limit where a path may lead
  (`AT_RESOLVE_BENEATH`, `AT_SYMLINK_NOFOLLOW_ANY`), and `getattrlistat` is missing.
- `open` uses host files directly. Paths are limited to 1024 bytes, and only
  the `open` flags listed above are supported.
- Descriptor 0 is read-only and descriptors 1 and 2 are write-only here, unless they are sockets.
- Sockets ignore `SO_DEBUG`, `SO_USELOOPBACK`, `SO_SNDLOWAT`, `SO_NOADDRERR` and `SO_NET_SERVICE_TYPE`,
  which `getsockopt` still gives back. Options that are not in the table of `Source/Sockets.rs` fail with
  `ENOPROTOOPT`, such as `TCP_CONNECTIONTIMEOUT` and `IP_RECVDSTADDR`. A full queue of a Unix datagram
  socket gives `EAGAIN` or waits, where macOS says `ENOBUFS`. Paths of Unix sockets have at most 108 bytes.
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
- A handler does not learn which process sent a signal. SIGEMT and SIGINFO cannot
  come from outside, because Linux does not have them.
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
