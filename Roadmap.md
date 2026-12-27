# Roadmap

Goal: run real unmodified macOS ARM64 programs on Linux x86_64 with FrostJIT.

Idunn runs small ARM64 programs with their own dynamic libraries, simple C programs with its own small libSystem, and one SDL2 game, Chocolate Doom. Real programs need more macOS-compatible libraries and much more OS support. For GUI programs, the plan is a clean-room AppKit that uses GTK on the host. Clean-room means we write our own implementation from public API descriptions and tests, without copying Apple code.

Main work:

- Dynamic loader: programs load with both fixup formats, weak symbols, re-exports and library start functions. Still missing are `dlopen` and thread-local variables.
- Runtime: grow our libSystem (math, dates, threads), or load user-supplied Apple libraries, plus memory calls, signals, threads, and Mach traps and ports.
- Objective-C and Foundation: support the Objective-C runtime ABI and need libobjc, NSObject, strings, collections, notifications, and run loops.
- GUI: implement a clean-room AppKit subset on top of GTK. Guest ARM64 libraries talk to a Rust host process that owns the GTK windows, widgets, and event loop.
- Drawing and media: add subsets of CoreGraphics, CoreText, CoreAnimation, and Metal as programs need them. Metal will go to Vulkan through a layer of our own called Bragi.
- SDL2: games reach the host's SDL2 through a bridge. Next are threads, OpenGL and the functions that more games need.
- Later: nib/storyboard loading, Swift and SwiftUI runtime support, WebKit, and other frameworks.

Milestones:

1. Add guest memory calls such as mmap, munmap, and mprotect, and fill in the system calls that libSystem needs.
2. Finish the Mach-O dynamic loader: `dlopen` and thread-local variables.
3. Add a minimal libobjc and Foundation implementation.
4. Add the GTK host bridge and a small AppKit subset: NSApplication, NSWindow, NSView, NSButton, NSTextField, and basic events.
5. Run a small AppKit test program built against our headers, then expand the API only as real programs need it.
6. Add real system libraries and broader runtime support until a real macOS program runs unmodified.

Limits:

- Full AppKit, SwiftUI, WebKit, and Metal support is not part of the first GUI phase.
- Signal delivery, threads, and many xnu and Mach calls are still missing.
- ARM64e binaries with pointer authentication are a later requirement.
