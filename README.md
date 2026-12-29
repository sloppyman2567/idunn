# Idunn

[![Version](https://img.shields.io/badge/dynamic/toml?url=https%3A%2F%2Fraw.githubusercontent.com%2Fsloppyman2567%2Fidunn%2Fmain%2FCargo.toml&query=%24.package.version&label=version&color=blue)](https://github.com/sloppyman2567/idunn/blob/main/Cargo.toml)

**Idunn runs Mac programs, and games for iPhone and iPad, on Linux.** It is for
programs made for Apple's ARM chips, on an ordinary x86-64 PC.
[FrostJIT](https://github.com/sloppyman2567/FrostJIT) translates the program's
code, and Idunn provides the Apple libraries it needs.

<img src="Docs/Images/roblox.png" alt="Roblox for the Mac running in a window on Linux" width="860">

*The Mac version of Roblox on Linux, in an online game of Prison Life.*

<img src="Docs/Images/subway-surfers.png" alt="Subway Surfers for iPhone and iPad running on Linux" width="420">

*The iPhone and iPad version of Subway Surfers on Linux, with a high score that was still there
after closing the game and starting it again.*

More pictures: [Chocolate Doom](Docs/Images/More/chocolate-doom.png) for the Mac, playing
[Freedoom](https://freedoom.github.io/), and [DevilutionX](Docs/Images/More/devilutionx.png) for iPhone and iPad,
in the free demo of Diablo.

It is early work. What runs today:

- Roblox for the Mac, online, with mouse and keyboard. It keeps you signed in. Some buttons inside a game do
  not work yet, and Roblox's servers once ended a game with error 268; we do not know why. Start it with
  `--stub-missing`. It needs Metal (see [Build](#build))
- Subway Surfers for iPhone and iPad, a game made with Unity. It keeps your progress and
  loads new game data from the internet. Its shop and signing in with Apple do not work, and Facebook and
  ads are not tested
- [DevilutionX](https://github.com/diasurgical/devilutionX) for iPhone and iPad, which plays
  Diablo, with picture, sound, mouse and keyboard
- the Mac version of [Chocolate Doom](https://www.chocolate-doom.org/), with picture, sound and keyboard
- these command line programs from Homebrew: `jq`, `lua`, `sqlite3`, `grep`,
  `rg` (ripgrep), `fd`, `tokei`, `tree`, `figlet`, `dos2unix`, `iconv`, `sbjson`,
  `xxhsum`, `hexyl`, `xargs`, `make`, `ninja`, `re2c`, and the compression programs `gzip`, `pigz`,
  `bzip2`, `brotli`, `lz4`, `xz` and `zstd`
- programs that use the whole terminal, such as `less`, `dialog`, `hexedit`, `bvi`,
  `cmatrix` and the games `moon-buggy` and `ninvaders`
- programs where you type line by line, such as `bc`, `lua` and Colossal Cave Adventure
  (`open-adventure`), with history and Tab
- `curl`, which downloads over HTTP and HTTPS. It needs `--allow-missing`
- `tag` from Homebrew, which reads and changes the Finder's tags on files. Its
  searches do not work, because they need Spotlight
- other simple command line programs written in C, C++ or Objective-C. Idunn has
  its own small version of Apple's Foundation library, with text, lists and files,
  and it brings the database SQLite

Most other Mac and iOS apps do not run yet. Loading data from the internet is new and has been tried with few apps. If a library or function is missing, Idunn
tells you its name. The [roadmap](Roadmap.md) says what comes next.

## Build

You need Rust, `make`, a C++ compiler, `clang` and `lld`. Games also need SDL2,
which most distributions call `sdl2`, `libsdl2-2.0-0` or `sdl2-compat`. Programs
that use zlib need it on your computer too (`libz.so.1`); nearly every
distribution installs it. Programs that use Foundation regular expressions,
or compare text without its accents, need ICU (`libicui18n.so` or its versioned name). Programs that load
data from the internet with Foundation need libcurl (`libcurl.so.4`), and those that check certificates
themselves need OpenSSL 3 or 4 (`libcrypto.so`). Idunn loads all of them on first use.

Programs that use Metal, Apple's graphics interface, also need CMake, LLVM and the
Vulkan headers when you build Idunn, and a Vulkan driver when you run them. On
Arch Linux:

```sh
sudo pacman -S cmake llvm vulkan-headers
```

Mac windows are new here. A program can open one, draw in it, and get
mouse and keyboard input. Simple buttons, pictures and alerts show. Text fields, menus and most
other controls do not yet, so most Mac apps with windows do not run so far. Windows of Mac and
iPhone apps have the app's icon in the titlebar. Windows need GTK 4.8 or newer
(`libgtk-4.so.1`), which most desktops already have. Games run faster with GTK 4.14 or newer.

```sh
git clone --recurse-submodules https://github.com/sloppyman2567/idunn.git
cd idunn
cargo build --release
```

If you cloned Idunn before, get the new parts with `git submodule update --init`.

Without `clang` and `lld` the build prints a warning, and only programs that
bring all their own libraries run.

## Run a program

```sh
target/release/idunn path/to/program [arguments...]
```

The program gets your environment, and its exit code becomes Idunn's. Programs
for both Intel and Apple chips ("universal" ones) work too, and programs only for Intel do not.

Idunn does not start a program that needs something it does not have. With
`--allow-missing` it starts anyway, and stops only if the program uses the
missing part. Chocolate Doom and `tag` need this:

```sh
target/release/idunn --allow-missing path/to/chocolate-doom -iwad path/to/freedoom1.wad -window
target/release/idunn --allow-missing path/to/tag --add Red path/to/file
```

To find out what a program still needs, use `--stub-missing` instead. The program
goes on without the missing parts as well as it can, and Idunn names each one
when the program first uses it. Expect wrong results and crashes:

```sh
target/release/idunn --stub-missing path/to/program
```

### Games for iPhone and iPad

An `.ipa` file is a zip file with the app in it. Unpack it and run the program in its folder.
For DevilutionX:

```sh
unzip devilutionx.ipa -d devilutionx
target/release/idunn --stub-missing devilutionx/Payload/devilutionx.app/devilutionx
```

Each app keeps its files in a folder of its own, `~/.local/share/idunn/` and the app's identifier.
Your progress is in there, so do not delete it. When you close the window, the game may go on unseen
for up to half a minute to finish saving. If you start it again in that time, its window opens when
the old one is done.

DevilutionX looks for Diablo's data there: put `diabdat.mpq` from your copy of the game, or the free
[`spawn.mpq`](https://github.com/diasurgical/devilutionx-assets/releases), into
`~/.local/share/idunn/com.diasurgical.devilutionx/Documents/`.

Many of these games only know fingers. With `--touch-keys` the arrow keys swipe from the middle of
the window, and the space bar taps there. The mouse still works as a finger:

```sh
target/release/idunn --stub-missing --touch-keys path/to/Game.app/Game
```

Subway Surfers starts the same way, and is best with `--touch-keys`. It also needs Metal (see [Build](#build)) and
[Swift's libraries](#programs-written-in-swift). Its files are in
`~/.local/share/idunn/com.kiloo.subwaysurfers/`.

Apps from the App Store are encrypted. Idunn cannot run those, and does not remove the encryption.

### Programs written in Swift

These need Swift's own libraries, which Idunn does not bring yet. You can build them with the Swift
compiler for Linux. You need about 6 GB of space, and it takes around ten minutes. Download Swift
6.4.4 from [swift.org](https://www.swift.org/install/linux/) and unpack it. You also need Swift's
source three times: of the same version, and of two old ones that still have the parts for Foundation,
Network and log messages. Run this in Idunn's folder, after building Idunn:

```sh
git clone --depth 1 --branch swift-6.4.4-RELEASE https://github.com/swiftlang/swift
git clone --depth 1 --branch swift-5.4.3-RELEASE https://github.com/swiftlang/swift swift-old
git clone --depth 1 --branch swift-5.2.5-RELEASE https://github.com/swiftlang/swift swift-older
Tools/Swift.sh path/to/swift-6.4.4-RELEASE-debian13 swift swift-old swift-older
```

You can delete all four folders afterwards. Swift programs that use Foundation for dates, data, text
and the like run then, also with `async`. Calendars and SwiftUI are still missing, so most apps do not
work yet.

### More about running programs

A Mac program keeps its files where it does on a Mac: settings and saves are in `~/Library`. Passwords and sign-ins
that it saves are in `~/Library/Keychains` and `~/Library/Cookies`. Only you can read them, but they are not encrypted.

Homebrew's downloads name their own libraries with placeholders such as
`@@HOMEBREW_PREFIX@@`. For a program with such libraries, like `jq` or `grep`, put the real
paths in with `llvm-install-name-tool -change`.

A Mac program can start other programs. Mac programs run in Idunn again, and
everything else, such as `/bin/sh`, runs as usual on your computer. Some Mac apps expect tools
that every Mac has. The installer of Roblox needs `unzip`, for example, so install it first.

Many apps write log messages that you do not see. This shows them in the terminal:

```sh
OS_ACTIVITY_DT_MODE=1 target/release/idunn path/to/program
```

Linux can also start Mac programs by itself, without `idunn` in front. `make`
needs this for projects whose Makefiles call `make` again. Run this in Idunn's
folder to turn it on:

```sh
printf '%s\n' ":idunn:M::\xcf\xfa\xed\xfe\x0c\x00\x00\x01::$PWD/target/release/idunn:" ":idunn-universal:M::\xca\xfe\xba\xbe\x00\x00\x00\x00:\xff\xff\xff\xff\xff\xff\xff\xe0:$PWD/target/release/idunn:" | sudo tee /etc/binfmt.d/idunn.conf && sudo systemctl restart systemd-binfmt
```

Then a Mac program starts by its path, such as `./program`. This stays on after
a restart. To turn it off:

```sh
sudo rm /etc/binfmt.d/idunn.conf && sudo systemctl restart systemd-binfmt
```

Idunn is not a sandbox: a program can read and change your files like any other
program you run.

## Test

```sh
cargo test
```

Some tests build real Mac programs with `clang` and `ld64.lld`. They are
skipped if either tool is not installed. The Metal and window tests never use your
graphics card or your screen. They need Mesa's software driver (`vulkan-swrast` on
Arch Linux), and the window tests also need `Xvfb` or `gtk4-broadwayd`. The test of certificates needs `openssl`. They are
skipped without them. If `xdotool` is there too, some tests also click and type, and one needs `setxkbmap`.

[Docs/Architecture.md](Docs/Architecture.md) describes how Idunn works and what
is missing.

## License

Idunn is available under the [MIT License](LICENSE). It is our own work and contains no Apple code.
Metal support uses [Indium](https://github.com/darlinghq/indium) by the Darling developers, which has a license of its
own (0BSD). Mac programs written in C++ use [LLVM's C++ library](https://libcxx.llvm.org/)
(Apache License 2.0 with LLVM exceptions). Idunn also
brings [SQLite](https://sqlite.org/), which is in the public domain.
