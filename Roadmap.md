# Roadmap

Goal: run real unmodified ARM64 programs for macOS and iOS on Linux x86_64 with FrostJIT.

Idunn runs command line programs such as `sqlite3`, `jq`, `lua`, `grep`, `pigz` and `tag`, and three games: Chocolate Doom for the Mac, and DevilutionX and Subway Surfers for iPhone and iPad. They use Idunn's own libraries, from libSystem and Foundation to small parts of AppKit, UIKit and Metal. Real programs need more of these libraries and much more OS support. The libraries for windows are clean-room: we write our own implementation from public API descriptions and tests, without copying Apple code.

## Reached

- Programs load with their own libraries, and load more with `dlopen` and `NSBundle`.
- Memory calls, threads, signals, `fork` and other processes work.
- Swift's core library, its concurrency (`async`) and its part of Foundation build with `Tools/Swift.sh`.
- Metal draws into windows, also with shaders that a game brings as text.
- The first game made with Unity, Subway Surfers, can be played and keeps its progress.

## Next

1. What Subway Surfers and similar games still miss: rich text on the screen (`UILabel` and others with `NSAttributedString`).
2. Connections over the network: `kqueue` in libSystem, and WebSocket tasks. Sockets, names and `NSURLSession` work.
3. Keys in Security (`SecKey`).
4. The installer of Roblox, the first real Mac program with a window of its own: its nib file and its alerts work. Next is what it calls to download and start the game (`NSTask`, `NSPipe`, SystemConfiguration, IOKit).
5. `NSTextField` in AppKit, and nib files in the newer format (`NIBArchive`).

## Main work

- **Runtime:** grow our libSystem, or load Apple libraries that the user supplies. Many xnu and Mach calls are still missing, and libiconv converts nothing yet.
- **Foundation:** grow it as real programs need it, with the rest of CoreFoundation's C functions.
- **Mac windows:** AppKit opens windows on top of GTK, handles events, shows what Metal and simple views draw, and reads the older nib files. Next are `CGContext`, more controls and visible menus.
- **iPhone and iPad:** UIKit shows what Metal draws, brings touches and keys, and places views with simple constraints. Next are gestures, several fingers, and drawing views and text.
- **Drawing:** subsets of CoreGraphics, CoreText and CoreAnimation as programs need them. In Bragi, our Metal, next are the shaders that it cannot translate yet.
- **SDL2:** Mac games reach the host's SDL2 through a bridge. Next are OpenGL and the functions that more games need.
- **Later:** storyboards, SwiftUI, WebKit, and other frameworks.

## Limits

- Full AppKit, SwiftUI, WebKit and Metal are not part of the first phase.
- arm64e programs with pointer authentication are a later requirement.
- OpenGL ES is not planned, because too few programs need it.
