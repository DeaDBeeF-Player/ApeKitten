# Development Workflow & Agent Guide

This document explains how to build, test, iterate, and continue development in **ApeKitten**.

## 1. End Goal & General Structure

ApeKitten is a clean-room, permissively licensed Objective-C 2.0 runtime (`runtime/`) and Cocoa-compatible framework layer (`ApeKitten/`) that compiles and runs macOS Objective-C (`-fobjc-arc -fblocks`) applications natively on Linux (`ubuntu:latest`, `aarch64`) using **GTK + Cairo + Pango + GLib** (**GTK 3.24+** by default, or **GTK4**: two separate builds of the same sources, selected with `make GTK=3|4`) and Apache-2.0 **`swift-corelibs-libdispatch`**.

The goal is that real-world macOS applications compile and run unchanged, without `#ifdef __linux__` hacks in application code. An application can build the sources of this repository with its own build system, see [Using ApeKitten from another build system](#using-apekitten-from-another-build-system).

### Directory Map

- `runtime/` — Custom Objective-C 2.0 runtime (`objc_runtime.c`, `objc_msgSend_{aarch64,x86_64}.S`, `objc/*.h`) and GCD-to-GLib main-queue bridge (`dispatch_glib_bridge.c`). **No `libobjc2`, no `gobjc`/`libobjc4`.**
- `ApeKitten/` — Framework umbrella passed via `-IApeKitten`:
  - `Cocoa/` — Umbrella `#import <Cocoa/Cocoa.h>`
  - `Foundation/` — Core types, collections, strings, `NSData`, `NSURL`/`NSURLSession` (libcurl), `NSUserDefaults` (JSON), `NSKeyedArchiver`, `NSNotificationCenter`, `NSTimer`, `NSUndoManager`, KVC/KVO (`NSKeyValueObserving`)
  - `CoreGraphics/` — `CGContextRef` & `CGImageRef` API (on Linux Cairo types, implemented in `AppKit/gtk/CRCoreGraphics.m`)
  - `AppKit/` — GTK-backed UI controls, windows, menus, toolbars, Auto Layout solver, Cairo/Pango drawing, pasteboard & DnD. `AppKit/gtk/` is the GTK3/GTK4 compatibility layer (`_cr_gtk.h`, `_cr_backend.h`), `AppKit/gtk3/` and `AppKit/gtk4/` hold the per-backend files (see `docs/ARCHITECTURE.md`)
  - `PDF/` — Parser for the PDF subset of icons (plain C, zlib) and its replay through CoreGraphics; `NSImage` loads PDF images through it
  - `QuartzCore/` — `CALayer`, `CAMetalLayer`, `CATextLayer`, `CATransaction`
  - `Metal/` & `simd/` — Honest-unavailable Metal stubs (`MTLCreateSystemDefaultDevice() == nil`) and vector/matrix types
  - `MediaPlayer/`, `CoreImage/`, `UniformTypeIdentifiers/` — Lightweight macOS-only framework stubs
- `examples/` — Standalone macOS-compatible sample apps (`hello-alert`, `sine-wave`, `image-loader`, `kitchen-sink`, `modern-menu`)
- `tests/` — Automated regression suite (`apekitten-tests`)
- `docker/` — `Dockerfile`, persistent dev container manager (`dev.sh`), and test runner (`test.sh`)
- `scripts/` — Ubuntu VM bootstrap (`bootstrap-ubuntu.sh`), source export (`export.sh`) and the refresh of the translations (`update-po.sh`)
- `po/` — Translations of ApeKitten's own texts, see [Translations](#translations)
- `external/tinytext` — Submodule, the library which looks up the translations (optional)
- `docs/` — Tracked architecture/environment/process docs (`docs/plans/` is gitignored for local backlogs and notes)

---

## 2. Docker Environment, Building & Running

All Linux builds and tests run inside a persistent `linux/arm64` (`aarch64`) Ubuntu container named `apekitten-dev` with the repository bind-mounted at `/work`.

### Container Lifecycle

```sh
./docker/dev.sh up                  # Build image (first time) and start persistent container
./docker/dev.sh status              # Check whether apekitten-dev is running
./docker/dev.sh exec <cmd...>       # Run any command in /work inside the container
./docker/dev.sh rebuild             # Rebuild image and recreate container (after Dockerfile changes)
./docker/dev.sh down                # Stop and remove container
```

### Building & Running Examples

```sh
# Build all examples (hello-alert, sine-wave, image-loader, kitchen-sink, modern-menu)
./docker/dev.sh exec make

# Clean build
./docker/dev.sh exec make clean all

# Run an example headlessly under Xvfb
./docker/dev.sh exec xvfb-run -a ./build/gtk3/hello-alert

# The same against GTK4 (needs libgtk-4-dev, in the image)
./docker/dev.sh exec make GTK=4
./docker/dev.sh exec xvfb-run -a ./build/gtk4/hello-alert
```

`make RUNTIME=apple` (default `RUNTIME=gnustep`) builds everything against the second runtime, `runtime-apple/` (Apple's
non-fragile ABI, see `runtime-apple/README.md`), into `build/apple-gtk$(GTK)`; it works with every target, for example
`./docker/dev.sh exec make GTK=3 RUNTIME=apple -j8 test` and `./docker/dev.sh exec xvfb-run -a ./build/apple-gtk3/kitchen-sink`.
Both GTK backends give the same test results with it as with the gnustep runtime. `syntax3` is gnustep only. The swift targets work with both runtimes (Swift subclasses need `RUNTIME=apple`), see [SWIFT.md](SWIFT.md).

`make` defaults to `GTK=3`; all output (objects, tests, examples) goes to `build/gtk$(GTK)`, so the backends do not
overwrite each other. `make clean` removes the directory of the selected backend only, `make clean-all` removes `build/`.
`PREFIX` (default `/usr/local`) is where libdispatch is looked up (`-I$(PREFIX)/include`, `-L$(PREFIX)/lib`).
`OPT` (default `-O2`) is the optimization, as in `Makefile.windows`: the tests run with the code that programs get, since
some faults show only in optimized code. `make OPT=-O0` is for a debugger; a build folder whose files were built with
another `OPT` is built again as a whole (`make OPT=-O0 BUILD_DIR=build/gtk3-O0` keeps both).

Test targets:

- `make GTK=4 test`: builds `build/gtk4/apekitten-tests` and runs all tests; all of them pass (about 330 tests; the harness prints `Summary: N/N tests passed`).
- `make test` (GTK3, the default): builds `build/gtk3/apekitten-tests` and runs all suites, the widget tests of `tests/test_appkit.m`
  included. It exits 0 when no test fails. Without a `DISPLAY` every suite runs in a process of its own, `TEST_JOBS`
  (default 8) of them at once, each on an Xvfb display of its own (`scripts/test-parallel.sh`), with one summary for
  all; a suite which does not come to its end is printed as `[FAIL] suite_NAME`. `make test TEST_JOBS=1`, or a given
  `DISPLAY` (`DISPLAY=:99`), runs all suites one after the other in one process: slower, but it also shows what one
  suite does to the next. Tests which cannot pass on GTK3 yet are listed in `tests/gtk3_expected_failures.txt`, one line each: the test name and
  a short reason. The summary then reads, for example,
  `Summary: 59/63 tests passed` and `Passed: 59, failed: 0, expected failures: 4, skipped: 4`. A listed test which
  fails prints `[XFAIL]` and is not counted as failed; a listed test which passes prints `[XPASS]` and counts as failed
  (delete its line), and so does a line which names no test (`[STALE]`). A test which is skipped on GTK3 (`SKIP_TEST`,
  listed as `[SKIP]`) gives its reason in the message and is not in the list. The list is read on GTK3 only (the
  Makefile passes its path as `CR_TEST_EXPECTED_FAILURES`), relative to the directory `make` runs in; GTK4 has no list.
- `make test-core`: runs only the backend independent suites (`runtime`, `arc`, `dispatch`, `foundation`,
  `metal`; `Summary: 31/31 tests passed`). `make GTK=4 test-core` works on GTK4, too (same five suites).
- The test program takes `--suite=NAME[,NAME...]` (`runtime`, `arc`, `dispatch`, `foundation`, `appkit`, `metal` and
  the others of `g_suites` in `tests/test_main.m`, or `core` for the backend independent ones; an unknown option or a
  list which matches no suite prints all names); without it every suite built into the program runs. `--only=X[,Y...]`
  runs only the tests whose name contains one of the substrings (with `--suite=`: those tests of those suites). A run
  limited this way says "scoped" in its summary line, and does not check for stale entries of the expectation list.
  `make test SUITE=a,b ONLY=x,y` does the same with the suites in parallel, which is much quicker for more than one suite.
- A full parallel run ends with its slowest tests, and `build/gtk3/apekitten-tests.test-times` (`gtk4`) has the time of
  every test. `CR_TEST_TIMES=FILE` makes the test program itself add them to a file.
- A test which runs the main loop of GTK for a while calls `cr_test_pump_steps_until_quiet()` (`tests/gtk_quiet_pump.h`):
  it ends when nothing is left to do and no timer is due in the rest of the time. A check that nothing happens later
  takes the whole time with `cr_test_pump_steps()`. A loop with a condition has its limit as a time, not as a number of
  these waits, which may be short.

- Where the tests write and find files: a test which needs a file or a folder of its own makes it under
  `cr_test_scratch_dir()` (`tests/test_harness.h`), never under a fixed path (`/tmp/x`, `build/x`) or the working
  directory. It is absolute, unique to the process (`apekitten-tests-<id>`, in `$TMPDIR` or `/tmp`; on Windows in the
  temporary folder of the Wine prefix) and removed with its contents when the program ends. The suites of GTK 3 and
  GTK 4, and of other checkouts, run at the same time and must not meet in a file (`test_url_file` and
  `test_autolayout_url_session_and_imageview` once failed from that). `CR_TEST_FILES`, when set, names the folder
  instead (and is not removed). The pictures which tests write for people to look at (`CR_TEST_SHOTS`) are the
  exception: they go to a named place of the build tree on purpose.
- A test does not depend on what an earlier test or suite left (NSApp, a theme, a key window, a pending message): it
  sets up what it needs, so that `--suite=X` and `--only=Y` give the result of the full run. For the colour tests
  `render_prepare_colours()` and `render_make_key(window)` (`tests/render_view.h`) do that; a test waits for its
  result (`pump_events_until`, `pump_until`) and does not count iterations of the main loop, since the three suites run
  in parallel on a loaded machine. In `tests/test_appkit.m` `PUMP_UNTIL(condition)` does that (up to 15 s, then the
  test fails with the condition as the message): use it for popovers, grabs, size allocation and anything else GTK
  settles a frame or more later, and wait for the condition the test asserts, not for the first one that is close.
- Every test runs in an autorelease pool of its own (`RUN_TEST`), and the program checks after each test, and after each
  suite, that no window is left visible (GTK: the visible windows of `NSWindow`s; Windows: `EnumWindows` of the
  process). A test which leaves one fails with `left N visible window(s)`, with the windows named (the harness hides
  them, so the next test does not meet them). Close what a test shows (`orderOut:`/`close`), and let the objects of a
  window go (no static or global reference to an `NSWindow`).
- A test which must not make GTK, GDK or GLib complain counts their messages with `cr_test_count_messages(levels)` and
  `cr_test_counted_messages()` (`tests/gtk_test_helpers.h`). A handler set with `g_log_set_handler()` hears nothing of
  GTK's messages (they are written with `g_log_structured()`), so such a count is always zero.

```sh
DISPLAY=:99 make test                   # everything on GTK3; or without DISPLAY: the suites run in parallel, under xvfb-run
DISPLAY=:99 make test-core              # the backend independent suites only
DISPLAY=:99 make GTK=4 test             # everything on GTK4
./build/gtk3/apekitten-tests --suite=foundation,metal
./build/gtk3/apekitten-tests --suite=arc --only=weak
```

- `make test-all`: a clean build and the full test run of GTK3, then of GTK4, as separate `make` invocations (`./docker/test.sh` runs it; `GTK=3 ./docker/test.sh` or `GTK=4 ./docker/test.sh` runs one backend).

#### Running under a real window manager

Xvfb alone has no window manager: no focus management, no decorations, dialogs are not centred on their parent, and nothing sends `WM_DELETE_WINDOW`. The no-WM runs (`DISPLAY=:99`) stay the default, and their screenshot baselines depend on the absence of a WM. For behaviour that needs one, the container has **openbox** (EWMH, decorations, move/resize/minimize/maximize, `WM_DELETE_WINDOW`, Alt+F4) plus `wmctrl`, `xdotool` and `x11-utils` (`xprop`, `xwininfo`). `scripts/xvfb-wm.sh` runs it on its own Xvfb display, `:98` by default (the display must not be one of the no-WM ones):

```sh
scripts/xvfb-wm.sh start                # Xvfb :98 (1280x900x24) + openbox, waits until `wmctrl -m` answers, prints ":98"
scripts/xvfb-wm.sh start -d :97 -s 1024x768x24   # another display / screen size
DISPLAY=:98 ./build/gtk3/kitchen-sink &  # sample apps and tools: DISPLAY=:98 wmctrl -lG, xprop, xwininfo, scrot
scripts/xvfb-wm.sh stop                 # stops only the processes it started (pids in /tmp/xvfb-wm-98.pids)
make test-wm                            # GTK3 suite under the WM (starts and stops the display itself)
make GTK=4 test-wm                      # GTK4 suite under the WM
make test-all-wm                        # test-all, then both suites under the WM
WM=1 ./docker/test.sh                   # ./docker/test.sh, then both suites again under the WM (WM=1 GTK=3 for one backend)
```

`make test-hidpi` / `make GTK=4 test-hidpi` is a HiDPI check of its own (`scripts/test-hidpi.sh`, not part of `make test`, `test-all` or `test-wm`): on a private 2560x1600 display with openbox (`CR_HIDPI_DISPLAY`, default `:97`) it starts each sample app (`hello-alert`, `sine-wave`, `image-loader`, `kitchen-sink`) with `GDK_SCALE=1` and with `GDK_SCALE=2`, finds the window of the process with `wmctrl -lp` and `xwininfo`, and asserts that its client size at scale 2 is exactly twice the size at scale 1 (the layout works in points, GTK scales), that SIGTERM ends the app with status 0 and that the log has no `CRITICAL`; then it runs the suite `hidpi` (`build/gtk*/apekitten-tests --suite=hidpi`: the scale of a window, handler images and drag icons at the scale of the screen, hairlines, text measurement, and child processes with `GDK_SCALE=2` and `1`). To look at a scale 2 window yourself: `DISPLAY=:98 GDK_SCALE=2 ./build/gtk3/kitchen-sink` on a display of at least 2560 pixels width, `scrot` shows device pixels.

`CR_WM_DISPLAY` overrides the default display number, `CR_WM` the window manager command. Window positions from `wmctrl -lG`/`xdotool getwindowgeometry` include the title bar; use `xwininfo -id` ("Absolute upper-left") for the client origin when aiming synthetic clicks. A lightweight WM is not GNOME or KDE: it does not replace a check on a real desktop (GTK3 client-side decorations, Wayland, portals).

`make test-pdf-asan` builds the PDF parser suite (`tests/test_pdficon.c`, no GTK, no display) with AddressSanitizer and UBSan and runs it; truncated, byte flipped and random inputs must neither crash nor leak. It needs zlib (`zlib1g-dev`) and the sanitizer runtime of clang (`libclang-rt-dev` on Ubuntu, in `docker/Dockerfile`; see the comment above the target in the `Makefile` for a toolchain without it). The suite `pdfcg` also compares with `pdftocairo` when it is installed (`poppler-utils`; optional, the test is skipped without it). The icon tests (suites `pdf`, `pdfcg`, `nsimagepdf` and the PDF test of `hidpi`) read the 17 PDFs of `tests/data/pdficon/icons` (relative to the root of ApeKitten, the working directory of every test run; `PDFICON_IMAGES_DIR` names another folder). A missing folder makes these tests FAIL with a message, they never skip: a broken checkout, or a sync to a container or a Windows run which left the folder out, must not pass silently. `tools/docker/sync.sh` copies every file of `git ls-files`, so a new file is only missing when it is neither tracked nor added.

GTK3 is the default and the primary backend; GTK4 stays supported and tested. Both pass the same suites; the file dialogs of GTK3 are a first version. `make syntax3` (with any `GTK`) runs a `clang -fsyntax-only` check of the GTK-using files in `ApeKitten/AppKit/` against `gtk+-3.0` (needs `libgtk-3-dev`) and prints the number of compile errors per file and in total; `make syntax3-tests` does the same for the files of `tests/`. Both write no object files and do not fail on errors. Use them to see quickly whether a change in a shared file still compiles on the other backend:

```sh
./docker/dev.sh exec make syntax3
./docker/dev.sh exec make GTK=4 syntax3   # same (it always checks against GTK3)
./docker/dev.sh exec make syntax3-tests
```

### Working on both GTK backends

- Shared AppKit files never call GTK API which exists in only one version. Put such a call behind a `_cr_gtk_*` wrapper in `ApeKitten/AppKit/gtk/_cr_gtk.h` (GTK4: forwards 1:1; GTK3: a 3.24 implementation), or into a backend file under `gtk3/` / `gtk4/` declared in `gtk/_cr_backend.h`.
- Every change in a shared file must keep `make GTK=4 test` all passing and `make test` (GTK3) with no failure beyond the list in `tests/gtk3_expected_failures.txt` (empty now), and `make syntax3` and `make syntax3-tests` at 0 errors; run `make test-all` before committing (`make test-all-wm` when focus, dialogs or window close are involved, `make test-hidpi` when sizes or images are).
- `tests/test_appkit.m` has no direct GTK calls: it uses `tests/gtk_test_helpers.h` (GTK4: 1:1; GTK3: the 3.24 equivalent, or `CR_GTK_TEST_SKIP_ON_GTK3` where the test makes no sense there). A test which cannot pass on GTK3 yet goes into `tests/gtk3_expected_failures.txt` with the reason, it is not weakened.
- Look at both backends when the change affects the look: screenshots of the same sample app on `build/gtk3` and `build/gtk4` (they do not have to be pixel-equal, GTK3 has to look reasonable).

### Using ApeKitten from another build system

An application does not have to use this `Makefile`: it can compile the runtime, Foundation and AppKit sources of this repository itself (for example as a convenience library per GTK version, or into a plugin). What it has to provide:

- the sources of `runtime/` (or `runtime-apple/`, see `RUNTIME`), `ApeKitten/Foundation/` and `ApeKitten/AppKit/` including the files of the chosen backend (`gtk3/` or `gtk4/`), and the `objc_msgSend_<arch>.S` of the target architecture (aarch64 or x86_64);
- the flags of the `Makefile`: `-fobjc-runtime=gnustep-2.0 -fobjc-arc -fblocks`, `-DCR_GTK=3` or `-DCR_GTK=4`, `-Iruntime -IApeKitten`, position independent code when it goes into a shared object, and the libraries `-ldispatch -lBlocksRuntime -lcurl -lz -lpthread -lm` next to GTK, Cairo and Pango;
- the two backends cannot be loaded into one process;
- for the translations of ApeKitten's own texts (optional): `-DCR_LOCALIZATION=1`, the sources of tinytext compiled with `-DTINYTEXT_STATIC`, its `src/` in the include path, and the C file which `tinytext_table.py --name _CRTranslations` makes from `po/*.po`. A program which has tinytext itself can use its own copy of the sources.

### Translations

ApeKitten shows a few texts of its own ("Search", "Hide Toolbar", "Undo", the titles of the file dialogs). They are English until the program calls `+[NSBundle crUseLanguage:]`. The texts of the program are its own business.

- A text which the user sees goes through `_CRLocalized(@"...")` (`ApeKitten/Foundation/_CRLocalization.h`). Whole sentences only, with `%@` for the parts, not pieces put together. A text which is ambiguous by itself has a context: `_CRLocalizedContext("key", @"Home")`.
- After adding or changing one, run `scripts/update-po.sh` (needs gettext) and translate it in `po/*.po`. `scripts/update-po.sh it` starts a new language.
- The `Makefile`s compile the translations in with [tinytext](https://github.com/DeaDBeeF-Player/tinytext), the submodule `external/tinytext` (`git submodule update --init`). Without the submodule or without `msgfmt` they build the English version, with a warning.

A build system which lists the sources has to learn about every new source or header file of this repository: keep such a list in step when adding files (list the sources of both backends, so that a source distribution is the same for every configuration).

### Visual Verification (Headless Screenshots)

When building or debugging GTK UI layout/drawing (use `./build/gtk3/...` for the GTK3 build), capture a screenshot inside Xvfb using `scrot`:

```sh
./docker/dev.sh exec sh -c '
  xvfb-run -a -s "-screen 0 1024x768x24" sh -c "
    ./build/gtk3/kitchen-sink &
    PID=\$!
    sleep 2
    scrot /tmp/screenshot.png
    kill \$PID 2>/dev/null || true
  "
'
```

### Verifying macOS Source Compatibility

Sample apps in `examples/` must compile and run unchanged on macOS:

```sh
clang -fobjc-arc -framework Cocoa examples/kitchen-sink/main.m -o /tmp/kitchen-sink && /tmp/kitchen-sink
```

### Native Linux / Ubuntu VM Export

To run outside Docker on an Ubuntu `aarch64` VM:
- Either clone the repo directly and run `./scripts/bootstrap-ubuntu.sh && make test`, or
- Run `./scripts/export.sh` to generate a self-contained zip archive.

---

## 3. Iteration Workflow for Agents

Follow this loop when implementing new APIs, fixing bugs, or porting target applications:

1. **Reproduce or Measure First**
   - For ApeKitten features/bugs: write a minimal failing test in `tests/` or example in `examples/`.
   - For porting an application: run the compile/link check against the application's sources inside `apekitten-dev` to get exact compiler/linker diagnostics.
2. **Check Existing Headers & Implementations**
   - Always inspect the relevant `ApeKitten/<Framework>/*.h` and `.m` files before adding declarations to avoid duplicate typedefs or shadowed ivars/properties.
   - Keep Foundation and AppKit cleanly separated (`Foundation` must not depend on `AppKit`).
   - A new or changed declaration that exists in Apple's SDK must carry exactly Apple's annotations (`nullable` inside `NS_ASSUME_NONNULL_BEGIN/END`, `NS_SWIFT_NAME`, `NS_ENUM`/`NS_OPTIONS`, `getter=`, `NS_DESIGNATED_INITIALIZER`, ...), spelled with the macros of `NSObjCRuntime.h`. Never keep an annotation that differs from Apple's because the implementation behaves differently: cast or silence narrowly in the `.m` file. On a Mac run `python3 -I tools/swift-headers/annotate_headers.py` (`--check` to only verify) and read `build/swift-headers-report.txt` (see `tools/swift-headers/README.md`).
3. **Implement or Stub Intentionally**
   - Implement real functionality when it is needed at runtime (layout, drawing, events, controls, collections, KVO, archiving, persistence).
   - Stub macOS-only or non-essential APIs cleanly (returning safe defaults / `nil` / `NO`) and keep stubs clearly identifiable (see Section 5).
4. **Enforce Zero Warnings**
   - Every file in `Makefile` compiles with `-Wall -Wextra`. Fix all warnings before committing.
   - When adding a new `.m` or `.c` source file, add its `.o` target to `CORE_OBJS` in `Makefile`.
5. **Run the Full Regression Suite**
   ```sh
   ./docker/test.sh
   ```
   This runs `make test-all` (a clean build and the full tests of GTK3, then GTK4) inside `apekitten-dev` under `xvfb-run -a`; `GTK=3 ./docker/test.sh` or `GTK=4 ./docker/test.sh` runs one backend. All tests must pass before committing a checkpoint.
6. **Commit Clean Checkpoints**
   - Commit logical batches (e.g., one feature or one compile/link milestone per commit) after `./docker/test.sh` passes.
   - Respect the user's git approval preference (do not commit without approval unless explicitly instructed).

### Running a Syntax / Compile Check Against an Application

With the application's sources present at `/tmp/app` inside `apekitten-dev` (set `APP_DIRS` to its include directories and `APP_PCH` to its prefix header, if it has one):

```sh
./docker/dev.sh exec sh -c '
  APP=/tmp/app
  INCS="-Iruntime -IApeKitten -I/usr/local/include $(pkg-config --cflags gtk+-3.0 cairo pango) -I$APP"
  for d in $APP_DIRS; do INCS="$INCS -I$d"; done
  PCH=""; [ -n "$APP_PCH" ] && PCH="-include $APP_PCH"
  PASS=0; FAIL=0
  for f in $(find $APP -name "*.m" | sort); do
    if clang -x objective-c -fobjc-runtime=gnustep-2.0 -fobjc-arc -fblocks -fsyntax-only \
         $PCH $INCS "$f" 2>/tmp/err.txt; then
      PASS=$((PASS+1))
    else
      FAIL=$((FAIL+1))
      echo "FAIL: $f"; head -n 5 /tmp/err.txt
    fi
  done
  echo "PASS=$PASS FAIL=$FAIL"
'
```

---

## 4. Maintaining the Test Suite (`tests/`)

### Structure

- `tests/test_harness.h` — Lightweight assertion macros (`ASSERT_TRUE`, `ASSERT_EQ`, `ASSERT_STR_EQ`, `RUN_TEST`).
- `tests/test_main.m` — Entry point calling each module's `run_*_tests()` function and printing `Summary: X/Y tests passed`. A run which ends before the summary (something called `exit()`) fails with a nonzero status.
- Test modules:
  - `tests/test_runtime.m` — Dynamic dispatch, inheritance, `super`, categories, protocols, `@synchronized`, fast enumeration, introspection
  - `tests/test_arc.m` — Scope dealloc, `.cxx_destruct`, `@autoreleasepool`, zeroing `__weak`, property reassignment
  - `tests/test_dispatch.m` — `dispatch_once`, serial/global queues, semaphores, `dispatch_main_queue` on GLib, `dispatch_after`, block cancel
  - `tests/test_foundation.m` — `NSObject`, tiny/constant/UTF-16/heap `NSString`, collections, `NSIndexSet`, notifications, JSON, undo, `NSKeyedArchiver`, `NSUserDefaults` disk persistence, extras/geometry, KVC/KVO; the file also builds and passes against Apple's Foundation (there the tests of `NSUserDefaults` write into the user's own preferences, unless the program which runs them sends the suites elsewhere)
  - `tests/test_undo.m` — suite `undo` (GTK and Windows): `NSUndoManager` as AppKit has it (probed on macOS): one undo step per run loop pass, explicit groups, action names set before or after the registration, redo names, levels, removal by target, a manager per window, `windowWillReturnUndoManager:`, the responder chain's `undoManager`, the Undo and Redo menu titles; a text field's typing as steps of its window's manager, and the undo and redo keys
  - `tests/test_modern_search.m` — suite `modernsearch` (Windows `modern_search`): the search for commands in the menus: matches, order, paths, ranges in UTF-16 units, what the delegates are asked, performing a result
  - `tests/test_modern_open.m` — suite `modernopen` (GTK): the menu bar which ApeKitten draws, in its window: the room it takes, opening its menus with the pointer and the keyboard, submenus, performing, everything that closes them, changes while they are open, a menu without a bar; the clock is the test's
  - `tests/test_menu_bar_visible.m` — suite `menubarvisible` (GTK; Windows `menu_bar_visible`): a hidden menu bar, ApeKitten's own and the toolkit's: the room and the frame of the window, shortcuts, what shows it for a moment and what doesn't, how it is left
  - `tests/test_modern_animation.m` — suite `modernanimation` (GTK 3; Windows `modern_animation`): these menus slide open and fade away: heights and opacity at each time, submenus, input from the first picture on and none for a menu which fades, the next menu while one fades, when nothing is animated; the clock is the test's. In all other suites these animations are off (`_CRAnimationsSetWanted`)
  - `tests/test_modern_field.m` — suite `modernfield` (GTK): the search field in the Help menu which ApeKitten draws: where it is, focus, results while typing, choosing and performing one, emptying and closing, the size of the menu, the shortcut Control+Shift+/
  - `tests/test_modern_item_views.m` — suite `modernitemviews` (GTK): the views of menu items in the menus which ApeKitten draws: the place, the mouse, also a drag and a release from elsewhere, the keys, `cancelTracking`, the view after the menu has closed, a context menu, a submenu and a menu of the bar, the title in the toolkit's menus
  - `tests/test_modern_result.m` — suite `modernresult` (GTK 3; Windows `modern_result`): the menus which show where a chosen result is, and the arrow at its row: which menus open and when, disabled results, those which open a submenu, long menus, another result, what closes them, the pointer in them; the clock is the test's
  - `tests/test_modern_direction.m` — suite `moderndirection` (GTK; Windows `modern_direction`): the menus which ApeKitten draws, read from right to left: where the direction comes from, the columns of a menu, its titles, the bar, the search field, the arrow keys, on which side menus open, the menus and the arrow of a search result; the clock is the test's
  - `tests/test_modern_reader.m` — suite `modernreader` (GTK; Windows `modern_reader`): what the menus which ApeKitten draws tell a screen reader: the rows and the items of the bar with the keyboard, the row the pointer rests on, the search field and its result, a context menu, nothing without a reader; heard through ATK, on Windows through the events of the system and a stand-in for its annotations (`tests/win32/accessible_names.h`)
  - `tests/test_modern_context.m` — suite `moderncontext` (GTK): the menus which ApeKitten draws without a bar: context menus, the lists of pop-up buttons and combo boxes, the menus of text fields and text views: opening by the pointer and by a key, the place, press-drag-release, the order of the messages and the action, one menu opened while another is open, a view or window which goes away, modal sessions, sheets, popovers, the toolkit's menus when these are switched off
  - `tests/test_menu_key.m` — suite `menukey` (GTK; Windows `menu_key`): the context menu by keyboard, with Shift+F10 and the Menu key: the place at the selection or at the edge of what shows, views, tables and outlines, the modern menus and those of the toolkit, the selection and the focus afterwards, key equivalents, event monitors and `keyDown:` which have the key before, one menu in a text
  - `tests/test_localization.m` — suite `localization` (GTK and Windows): ApeKitten's own texts are English without a language, `+[NSBundle crUseLanguage:]` and its fallbacks, the Undo titles, the search field and the Cancel button of an alert in German, the titles of the standard menu items (toolbar, full screen, sidebar, undo, redo) in several languages
  - `tests/test_foundation_copy.m` — suite `foundationcopy` (Windows `foundation_copy`): `copy`/`mutableCopy` and `isEqual:`/`hash` of the collections, data, URLs, strings and attributed strings as Foundation does them (probed on macOS), and constant strings with characters beyond ASCII
  - `tests/test_copying.m` — suite `copying` (GTK and Windows): which classes can be copied (`copyWithZone:`), copies of immutable objects, of a program's own classes and of blocks, the end of the program for an object which cannot be copied, and the equality of colours (components, colour spaces, semantic colours) as in AppKit
  - `tests/test_foundation_types.m` — suite `foundationtypes` (Windows `foundation_types`): `NSMutableData` and the description of `NSData`, `NSDate` (with the descriptions of Foundation's calendar), `NSIndexPath`, `NSCountedSet`, `NSMutableOrderedSet`, `NSCharacterSet` and `NSMutableCharacterSet` (the standard sets as probed on macOS), `NSMapTable`, `NSPointerArray`, the options of `NSHashTable` and the enumerators of the collections; the file also builds and passes against Apple's Foundation
  - `tests/test_string_utf16.m` — suite `string16`: `NSString` lengths, indices, ranges, `NSMutableString` edits and `NSScanner` locations in UTF-16 units (values from Apple's Foundation), sanitized UTF-8, UTF-16 encodings, long-string loops, threads sharing one string
  - `tests/test_utf_text.c` — suite `utftext` (plain C, `make test-utf-text-asan` runs it under ASan/UBSan): case mapping (all code points pinned to macOS by a digest, final sigma, capitalizing), folding, canonical decomposition, comparison, collation and search on UTF-8, with the values printed by a probe against Apple's Foundation. The tables are generated: `scripts/gen_unicode_data.py` (Unicode 17.0.0, input fetched outside the repository; see its header) writes `ApeKitten/Foundation/_CRUtfData.c`
  - `tests/test_string_unicode.m` — suite `stringunicode`: the `NSString` side of the same (uppercaseString, capitalizedString, caseInsensitiveCompare:, compare:options:, localizedCompare: and relatives, rangeOfString:options:) and the typical uses (uppercasing field values, letter detection of keys, sorting of file and item names)
  - `tests/test_appkit.m` — (widget tests, run on both backends through `tests/gtk_test_helpers.h`) `NSApplication`, `NSAlert`, `NSWindow`, `NSStackView`, `NSSlider`, Cairo drawing, Auto Layout, `NSURLSession`, `NSImageView`, pasteboard, menus, toolbars, fonts, tables, panels, events/DnD, `CoreGraphics`
  - `tests/test_metal.m` — `simd` types, `MTLCreateSystemDefaultDevice() == nil`, `CALayer`/`CAMetalLayer`

### Adding Tests

1. Add a `static void test_my_feature(void)` function in the appropriate `tests/test_*.m` file and invoke it via `RUN_TEST(test_my_feature);` in that file's `run_*_tests()`.
2. If adding a brand-new `tests/test_foo.m` file:
   - Add `$(BUILD_DIR)/test_foo.o` to `TEST_OBJS` in `Makefile` (add `$(GTK_CFLAGS)` rule if it includes GTK/AppKit internals).
   - Declare `extern void run_foo_tests(void);` and call it in `tests/test_main.m`.
3. For tests that exercise GTK windows/dialogs or `NSAlert`, run them via `./docker/test.sh` (which wraps execution in `xvfb-run -a`). They run on both backends: do not call GTK directly in `tests/test_appkit.m`, add or use a wrapper in `tests/gtk_test_helpers.h`. If the test cannot pass on GTK3 yet, add its name and the reason to `tests/gtk3_expected_failures.txt`, or use `SKIP_TEST(reason)` when the test makes no sense on GTK3 at all.

---

## 5. Finding Real Implementations vs. Stubs

Because ApeKitten supports both real runtime behavior and compile-time compatibility for macOS-only APIs, new agents should know which layers are real and which are stubs.

### Current Implementation Matrix

| Layer / Component | Status | Notes & Source Files |
|---|---|---|
| **ObjC 2.0 Runtime & ARC** | **Real** | `runtime/objc_runtime.c`, `runtime/objc_msgSend_{aarch64,x86_64}.S` — dispatch, ARC, weak zeroing, struct properties, dynamic `isa`-swizzling (`objc_allocateClassPair`, `class_addMethod`). `aarch64` and `x86_64`. |
| **GCD (`libdispatch`)** | **Real** | Apache-2.0 `swift-corelibs-libdispatch` + `runtime/dispatch_glib_bridge.c` pumping the main queue into `GMainContext`. |
| **Foundation Core** | **Real** | `Foundation.m`, `NSCollections.m`, `NSServices.m`, `NSKeyedArchiver.m`, `NSFoundationNet.m`, `NSExtra.m`, `NSFoundationMore.m`, `NSCharacterSet.m`, `NSKeyValueObserving.m` — strings (incl. UTF-16 literals & tiny strings), arrays/dicts/sets/ordered sets/index sets/hash and map tables/pointer arrays, mutable data, dates, index paths, character sets, JSON, file I/O, libcurl `NSURLSession`, `NSUserDefaults` JSON persistence, `NSKeyedArchiver`, `NSTimer` (GLib), `NSUndoManager`, KVC & dynamic-subclass KVO. |
| **CoreGraphics** | **Real** | `ApeKitten/AppKit/gtk/CRCoreGraphics.m` — Cairo-backed `CGContextRef` & `CGImageRef`, including `CGContextClipToMask` and `CGContextDrawImage`. As on macOS `CGContextDrawImage` and `-[NSImage drawInRect:fromRect:operation:fraction:]` draw upside down where y points down (a flipped view); `-[NSImage drawInRect:]`, `respectFlipped:YES` and, inside AppKit, `_crb_draw_image` draw upright. |
| **AppKit Core UI** | **Real (GTK3 and GTK4)** | `NSApplication.m`, `NSAlert.m`, `NSView.m`, `NSWindow.m`, `NSScreen.m`, `NSCursor.m`, `NSControl.m`, `NSButton.m`, `NSSlider.m`, `NSTextField.m`, `NSImage.m`, `NSBox.m`, `NSImageView.m`, `NSProgressIndicator.m`, `NSPopUpButton.m`, `NSMenu.m`, `NSToolbar.m`, `NSScrollView.m`, `NSSplitView.m`, `NSTabView.m`, `NSPopover.m`, `NSSegmentedControl.m`, `NSColorWell.m`, `NSGridView.m`, `NSTextView.m`, `NSPasteboard.m`, `NSDragging.m`, `NSPanels.m`, `NSColorPanel.m`, `NSWorkspace.m`, the drawing files (`NSColor.m`, `NSBezierPath.m`, ...) — `NSWindow` (`GtkWindow`), `NSAlert`, `NSView` (`GtkDrawingArea` + subview tree + mouse/drag/scroll/key/DnD controllers), Auto Layout solver (`_CRAutoLayoutContainerView`), `NSStackView` (`GtkBox`), `NSSlider`, `NSButton`, `NSTextField`, `NSScrollView`, `NSSplitView`, `NSMenu` (`GtkPopoverMenuBar`; `GtkMenuBar` on GTK3), `NSToolbar`, `NSTableView`/`NSOutlineView`, `NSPopUpButton`, `NSTabView`, `NSSegmentedControl`, `NSGridView`, `NSTextView`, `NSOpenPanel`/`NSSavePanel` (`GtkFileDialog`; `GtkFileChooserNative` on GTK3), `NSColorPanel` (a window of the library's own views), `NSFontManager` (Pango), Cairo/Pango text & path drawing. |
| **AppKit Compat & Helpers** | **Mixed** | Real: `NSSplitViewController` (`NSSplitViewController.m`), `NSPasteboardItem` (`NSPasteboard.m`), `NSAnimationContext` and `animator` (`NSAnimationContext.m`; by default the frame and opacity of a window, the frame of a view and the constant of a constraint are animated, `docs/STUBS.md`), `NSTrackingArea` (`NSViewExtras.m`, `NSView.m`, `_CREventDispatch.m`). Stubbed/minimal: `NSVisualEffectView` (`NSViewExtras.m`), `NSTrackingSeparatorToolbarItem`, `NSLayoutManager`, `NSGridRow`/`NSGridColumn` metadata. |
| **PDF images** | **Real (icon subset)** | `ApeKitten/PDF/pdficon*.c` (parser, content streams, Flate through zlib) and `pdficon_cg.m` (replay through CoreGraphics); `NSImage` uses it for files starting with `%PDF`. No text, shadings or patterns. |
| **QuartzCore** | **Minimal / Stub** | `ApeKitten/QuartzCore/QuartzCore.m` — `CALayer` tree/properties stored, `CAMetalLayer -nextDrawable` returns `nil`, `CATransaction` tracks state, `CACurrentMediaTime` uses `clock_gettime`. `CAAnimation.m`: `CAMediaTimingFunction` is real, `CABasicAnimation` only describes what an `animator` does. |
| **Metal & simd** | **Intentional Stub** | `ApeKitten/Metal/Metal.m` — `MTLCreateSystemDefaultDevice()` returns `nil` so apps fall back cleanly. `ApeKitten/simd/simd.h` has real C vector/matrix types. |
| **MediaPlayer, CoreImage, UniformTypeIdentifiers** | **Intentional Stub** | 1-file no-op stubs under `ApeKitten/MediaPlayer/`, `ApeKitten/CoreImage/`, `ApeKitten/UniformTypeIdentifiers/` for macOS-only features. |

### How to Inspect Any Specific Method Quickly

Many classes in `AppKit` have real GTK-backed core methods alongside lightweight stub methods added for compile compatibility (e.g., macOS-only window/table flags, sheets, or rarely used accessors). To check whether a method is real or a stub:

1. **Locate the `@implementation` block:**
   ```sh
   grep -rn "@implementation NSTableView" ApeKitten/
   ```
2. **Inspect the method body** directly in the `.m` file:
   - Real implementations interact with `_gtkWidget`, Cairo (`cairo_*`), Pango (`pango_*`), GLib (`g_*`), or internal state (`_subviews`, `_columns`, etc.).
   - Compile-compatibility stubs typically have empty bodies `{}`, `(void)arg;`, or return a fixed default (`nil`, `NO`, `-1`, `NSZeroRect`).
3. **Find all empty/no-op stubs in a file:**
   ```sh
   grep -n "return nil;\|(void)\|{\s*}" ApeKitten/AppKit/NSWorkspace.m
   ```

---

## 6. Key Runtime & Toolchain Pitfalls

Keep these `gnustep-2.0` + custom-runtime details in mind when debugging:

- **Control metrics are AppKit's, measured, not guessed:** with the macOS 27 SDK an `NSTextField` (square or rounded bezel) and a regular `NSButton` have a `fittingSize` height of 24 points (22 with older SDKs); the text of a 13 pt field starts 7 pt from the left edge (the placeholder at the same x), its 16 pt line box starts 4 pt below the top, and the ink of "Hxgy" spans 7.5 to 19 pt of the 24. The GTK default style (`_cr_install_default_style` in `CRApp.m`) is aligned to this and `tests/test_popover_fit.m` checks it by rendering; to re-measure, build a small Objective-C program with `clang -fobjc-arc -framework Cocoa`, render a view with `-cacheDisplayInRect:toBitmapImageRep:` and print the ink bounding box. An Auto Layout popover content is measured by `NSPopover` (GTK: the popover follows the content's fitting size when the content changes).
- **Selectors are compared with `sel_isEqual`, never `==`:** `@selector(x)` compiled into different shared objects (the application, a plugin, `libapekitten`) are different pointers, so `menuItem.action == @selector(x)` or `commandSelector == @selector(cancelOperation:)` never matches on Linux/Windows (it works on macOS). A test cannot show this inside one binary; run `scripts/check-selector-compare.sh <app source dir>` over application code instead (exit 1 and the lines when something is found). `make check-selectors` runs it over `ApeKitten/`, `examples/` and `tests/` (and its self-test, `scripts/test-check-selector-compare.sh`, with the files of `tests/selector-compare-fixtures/`); `make test` and `make -f Makefile.windows test` run it first. A line which is fine (both selectors come from one module) gets the comment `// check-selector-compare: ok` and the reason; lines with `strcmp` and comparisons with nil/NULL/constants are not reported. An application should run the script over its own sources in its build or CI. See "Modules" in `docs/WINDOWS.md`.
- **Small string literals (`<= 8` ASCII bytes):** Clang emits tagged pointers (tag `4`) dispatched to `_NSTinyString` in `ApeKitten/Foundation/Foundation.m`.
- **Non-ASCII `@"..."` literals:** Clang emits UTF-16 `NSConstantString` structs (`(_flags & 3) == 2`), decoded to UTF-8 on demand in `NSConstantString -UTF8String`.
- **Atomic struct properties:** Clang emits calls to `objc_getPropertyStruct` / `objc_setPropertyStruct` / `objc_copyStruct` (implemented in `runtime/objc_runtime.c`).
- **Dynamic KVO & `class_addMethod`:** `struct objc_method_list` uses a flexible array member `methods[]`; always allocate `sizeof(struct objc_method_list) + count * sizeof(struct objc_method)`.
- **Calling `IMP` directly under `-Wall -Wextra`:** Cast function pointers through `(void *)` (e.g. `((void (*)(id, SEL, id))(void *)imp)(...)`) to avoid `-Wcast-function-type-mismatch`.
- **Nullability macros:** `NS_ASSUME_NONNULL_BEGIN` / `NS_ASSUME_NONNULL_END` expand to `_Pragma("clang assume_nonnull begin/end")` in `ApeKitten/Foundation/NSObjCRuntime.h` so macOS headers using `nullable`/`nonnull` compile without `-Wnullability-completeness` noise.
