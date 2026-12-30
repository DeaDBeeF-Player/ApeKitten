# Linux / Docker Build Environment

## Target Environment

- Base image: `ubuntu:26.04`
- Architecture: `linux/arm64` (`aarch64`)
- Compiler: `clang` 21.1.8 (no `gobjc` / GPL runtime)

## Persistent Dev Container

Use `docker/dev.sh` to keep a single `apekitten-dev` container running in the background (`sleep infinity` with the repo bind-mounted at `/work`) instead of starting a new container on every build/test:

```sh
./docker/dev.sh up                  # build image if needed & start persistent container
./docker/dev.sh exec make run       # run any command inside the running container
./docker/dev.sh status              # check container status
./docker/dev.sh rebuild             # rebuild image and recreate container (after Dockerfile changes)
./docker/dev.sh down                # stop and remove container
```

The container is started with `docker run --init`: an init process is its PID 1 and reaps finished processes, which `sleep` would leave as `<defunct>` (Xvfb, dbus, programs started in the background). A container made before that, or by hand without `--init`, gets it when it is made again (`./docker/dev.sh rebuild`).

## Regression Test Suite

Run all unit tests (`tests/`) and the `hello-alert` smoke test inside the persistent `aarch64` container (auto-starts it if not running):

```sh
./docker/test.sh            # both GTK backends, one after the other (make test-all)
GTK=3 ./docker/test.sh      # only GTK3, the default backend (GTK=4 for only GTK4)
```

The container needs `libgtk-3-dev` for the GTK3 run: rebuild the image (`./docker/dev.sh rebuild`) if it was built before GTK3 support.

## Key Toolchain Notes

- Clang on Linux requires `-fobjc-runtime=gnustep-2.0` to accept `-fobjc-arc`.
- `runtime/` provides ARC-compatible `<objc/objc.h>` and `<objc/runtime.h>` headers plus a minimal `gnustep-2.0` ABI runtime (`objc_runtime.c` + `objc_msgSend_aarch64.S` or `objc_msgSend_x86_64.S`, by target architecture; the Docker scripts here run `aarch64` only).
- Under `-fobjc-runtime=gnustep-2.0` on 64-bit, Clang emits:
  - `NSConstantString` static structs for string literals longer than 8 bytes.
  - Tagged small-object pointers (tag `4`, 7-bit packed ASCII) for short string literals (`<= 8` ASCII chars, e.g., `@"OK"`), handled by `_NSTinyString` in `ApeKitten/Foundation/Foundation.m`.
- Installed in the Docker image: `clang`, `cmake`, `ninja-build`, `git`, `libblocksruntime-dev`, `libcurl4-openssl-dev`, `ca-certificates`, `libgtk-4-dev`, `libgtk-3-dev`, `gsettings-desktop-schemas` (the `org.gnome.desktop.interface` settings the GTK3 styling tests write; without it GTK 3 has no desktop preferences to read), `xvfb`, `scrot`, `openbox`, `wmctrl`, `xdotool`, `x11-utils`, `make`, `pkg-config`, `locales`, plus `swift-corelibs-libdispatch` (Apache-2.0, tag `swift-6.4.4-RELEASE`, built from source into `/usr/local`).
- **Locale with a decimal comma:** the image has `de_DE.UTF-8`, which the tests of numbers set themselves (`tests/comma_locale.h`); without such a locale they are skipped, with a line that says so. An existing container gets it with `apt-get update && apt-get install -y --no-install-recommends locales && localedef -i de_DE -f UTF-8 de_DE.UTF-8` or `./docker/dev.sh rebuild`.
- **Window manager:** the image has `openbox`, started by `scripts/xvfb-wm.sh` on a separate Xvfb display (`:98` by default; the shared no-WM display is `:99`, its screenshots must stay WM-free). `make test-wm` / `make GTK=4 test-wm` / `WM=1 ./docker/test.sh` run the suites under it; see "Running under a real window manager" in `docs/DEVELOPMENT.md`. An existing container gets the packages with `apt-get install -y openbox wmctrl xdotool x11-utils` or `./docker/dev.sh rebuild`.
- `make test` runs `apekitten-tests` under `xvfb-run -a` when `DISPLAY` is unset, verifying real GTK windows and dialogs headlessly. `make` defaults to `GTK=3` and writes to `build/gtk3/`; `make test` runs all tests on GTK3 (the widget tests which wait for later parts of the GTK3 work are in `tests/gtk3_expected_failures.txt` and count as expected failures; the exit status is 0 when nothing else fails), `make GTK=4 test` runs them on GTK4 (all pass) and `make test-core` only the backend independent ones; `make syntax3` counts the GTK3 compile errors (needs `libgtk-3-dev`, in the image since the GTK3 work started; run `./docker/dev.sh rebuild` to pick it up).
