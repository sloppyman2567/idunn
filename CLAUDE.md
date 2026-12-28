# Instructions for AI agents

Idunn runs unmodified ARM64 programs for macOS and iOS on x86-64 Linux. Read
[Docs/Architecture.md](Docs/Architecture.md) for the part you change, and
[Roadmap.md](Roadmap.md) for the direction. `AGENTS.md` is a link to this file, so
edit only `CLAUDE.md`.

## Check against sources

Do not write Apple's behavior, layouts, constants or error codes from memory. Look
them up first, in this order:

1. Apple's documentation: developer.apple.com, and the manual pages of macOS.
2. Apple's published source, such as xnu, libpthread, dyld and libdispatch at
   github.com/apple-oss-distributions, for system calls, layouts and exact results.
3. Other specifications: the Arm architecture manual, Mach-O, POSIX, Unicode.
4. What a real program imports and calls. This shows what is needed, not what the
   right result is.

- If the sources disagree or say nothing, say so in the commit message. Do not
  present a guess as a fact.
- Where a number or rule is not obvious, name its source in a short comment, such as
  `// xnu kern_sig.c`.
- In your report, separate what you checked against a source from what you only saw
  in a test.

**No Apple code.** Idunn is MIT-licensed. Read published source for facts, and write
your own code. AppKit, UIKit, AVFAudio and AudioToolbox are clean-room
implementations: use only public documentation, the names that programs import, our
own tests, and openly licensed sources for numbers of constants. Never use a
disassembly of Apple's libraries, or code from GNUstep, Cocotron or Darling's
frameworks. Never commit files of a game or another program.

## Fix the cause

- Reproduce the failure, and trace it to the first wrong value. The last line in a log
  is often not the cause.
- With `--stub-missing`, a missing function returns zero and the program goes on. A
  crash can come much later, somewhere else.
- Implement what is missing. Do not hide a crash with a special case for one program,
  an invented result or a check that swallows the error.
- If something can only be done in part, make it fail as Apple documents, and list the
  gap under "Not there" in `Docs/Architecture.md`.
- Do not work around encryption, purchases or copy protection.

## Write code that lasts

- Follow the style and names of the files next to yours. Look for an existing helper
  before you write one.
- Use a table or generator for repeated cases, such as the `.def` files.
- Keep each change to one purpose. Do not add options, files or layers that nothing
  needs yet. Leave no debug output, dead code or commented-out code.
- Comments say why, or name a source. They do not repeat the code.
- Support other distributions, kernels, desktops and graphics cards, not just the
  computer you work on.
- Check sizes, offsets and pointers that come from a program. It must not be able to
  crash Idunn itself.
- Never edit `External/` for a fix here. Those are other projects.

## Test

```sh
cargo test --test threads -- --nocapture   # one suite
cargo test -- --nocapture                  # all of them
cargo fmt --check
```

- **A skipped test still says `ok`.** Look for `skipped:` in the output. The Metal,
  AppKit and UIKit tests need the tools under "Test" in `README.md`. Without the Vulkan
  headers (installed, or in `VULKAN_SDK`), Idunn itself is built without Metal.
- Add a small test for each fix, in the fixture that covers that area. It must fail
  without the fix. Test errors and limits too, not only the normal case.
- Take expected values from a source, not from what our code returns.
- Run the suites of what you changed. Run all of them after a change to memory,
  threads, signals, atomics or the loader.
- Then try a real program that uses the change. Compare its output with the same
  program on macOS, or its Linux version, where you can.
- Run games and other downloaded programs in a sandbox without network or access to
  the home folder. Idunn is not a sandbox.
- Do not use the real graphics card or screen for tests unless you are asked to.

## Review before you say it is done

Read your whole `git diff` as if someone else wrote it, and fix what you find:

- [ ] It matches the sources, including errors, edge cases and ownership of objects.
- [ ] Reference counts, locks, signals, `fork` and other threads are handled.
- [ ] Order is right where a source and a result can be the same register or buffer.
- [ ] Widths, signs and overflows are right.
- [ ] A test covers it, and you saw that test run, not skip.
- [ ] Comments and docs that it made wrong are fixed. Search for each name you removed
      or changed.
- [ ] Nothing unrelated is in it.

Then report plainly: what changed, what you checked and how, what failed, and what is
not tested. Do not call something complete when part of it is missing.

## Docs and commits

- Update `Docs/Architecture.md` in the same change. Update `README.md` when users see a
  difference, and `Roadmap.md` when a goal is reached.
- `README.md` is for people: plain words and short commands. Internals belong in
  `Docs/Architecture.md` and commit messages.
- A commit has one purpose. Its first line says what it does, and its text says why,
  which sources were used, what was tested and what was not.
- Other people and agents may have uncommitted work in this folder. Run `git status`
  first, commit only your own changes, and never discard theirs.
- Never push unless the maintainer asks for it.
