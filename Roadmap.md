# Roadmap

Goal: run real unmodified macOS ARM64 programs on Linux x86_64 with FrostJIT.

Idunn runs ARM64 programs with their own dynamic libraries, command line programs such as `sqlite3`, `jq`, `lua`, `grep`, `pigz` and `tag` with its own small libSystem and Foundation, and two SDL2 games, Chocolate Doom and the iOS version of DevilutionX. Real programs need more macOS-compatible libraries and much more OS support. For GUI programs there is the start of a clean-room AppKit that uses GTK on the host. Clean-room means we write our own implementation from public API descriptions and tests, without copying Apple code.

Main work:

- Dynamic loader: programs load with both fixup formats, weak symbols, re-exports and library start functions, and load more libraries with `dlopen` and `NSBundle`.
- Runtime: grow our libSystem (sockets, `kqueue`, real conversions in libiconv), or load user-supplied Apple libraries, plus memory calls, and Mach traps and ports. zlib works, with the host's zlib behind it.
- Objective-C and Foundation: our libobjc runs classes, messages, ARC, blocks and exceptions. A small Foundation has strings, collections, numbers, dates, URLs, files, property lists, notifications, run loops and threads. The first of CoreFoundation's C functions are there. Next are the others.
- GUI: a clean-room AppKit subset on top of GTK opens windows, handles events and shows what Metal draws. Next are drawing with CoreGraphics, controls and visible menus. Guest ARM64 libraries talk to a Rust host process that owns the GTK windows, widgets, and event loop.
- Drawing and media: add subsets of CoreGraphics, CoreText and CoreAnimation as programs need them. Metal goes to Vulkan through Bragi, a layer of our own on top of Indium. It computes, and draws into textures and windows, also with shaders that a game brings as text. Next are the shaders that it cannot translate yet, and what real programs miss.
- iOS: a small clean-room UIKit shows what Metal draws and brings touches and keys. Next are gestures, several fingers, and drawing views.
- SDL2: games reach the host's SDL2 through a bridge. Next are OpenGL and the functions that more games need.
- Later: nib/storyboard loading, SwiftUI, WebKit, and other frameworks.

Milestones:

1. Add guest memory calls such as mmap, munmap, and mprotect, and fill in the system calls that libSystem needs.
2. Bring what iOS games need next: the classes behind Swift's part of Foundation (calendars, JSON, user defaults, operation queues), Swift's concurrency, connections over the network and OpenGL ES. Swift's core library and its part of Foundation, a small UIKit, audio queues and units, the C++ library and Grand Central Dispatch work, and DevilutionX can be played.
3. Grow Foundation as real programs need it. Run loops work.
4. Add NSButton and NSTextField to AppKit, and what they need to draw. NSApplication, NSWindow, NSView and basic events work in a test program.
5. Run the first real program with AppKit, then expand the API only as real programs need it.
6. Add real system libraries and broader runtime support until a real macOS program runs unmodified.

Limits:

- Full AppKit, SwiftUI, WebKit, and Metal support is not part of the first GUI phase.
- Many xnu and Mach calls are still missing.
- ARM64e binaries with pointer authentication are a later requirement.
