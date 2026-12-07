# LaserGRBL on Linux (Wine)

Build and run the **unmodified** upstream WinForms LaserGRBL on Linux.

```
make build                                  # dotnet build -> bin/Release/net48/
./run.sh --port /dev/ttyUSB0                # launch, laser on COM10
```

This directory only adds build/run plumbing; nothing in `../LaserGRBL` or
`LaserGRBL.sln` is modified, so the Windows build is unaffected.

## How it differs from the upstream packaging

LaserGRBL is a .NET Framework 4.x / WinForms application. It is normally built
with Visual Studio and shipped with .NET Framework installed on the machine.
Here:

* `LaserGRBL.Wine.csproj` compiles the original sources as `net48` with the
  `dotnet` SDK. The .NET Framework **reference assemblies come from NuGet**
  (`Microsoft.NETFramework.ReferenceAssemblies`), so no Windows or MSBuild
  install is required. `System.Resources.Extensions` +
  `GenerateResourceUsePreserializedResources` are needed because dotnet's
  `GenerateResource` task cannot use `BinaryFormatter` for the icons/images in
  the `.resx` files.
* `gen-items.py` writes `items.props` by parsing `../LaserGRBL/LaserGRBL.csproj`.
  That project lists all 748 `.cs` and 434 `.resx` files one by one, and a few
  `.cs` files on disk are deliberately *not* compiled, so a `**/*.cs` glob
  would not reproduce the Windows build (it breaks on the vendored ExCSS
  sources, for example). `Link` metadata preserves the embedded-resource names
  and output layout, which matters because `RasterConverter/` and `SvgConverter/`
  both contain `ConvertSizeAndOptionForm.resx`.
* The assembly is built as **PE32 (x86)**, matching the 32-bit Wine prefix that
  upstream recommends. (`-p:PlatformTarget=x64` builds PE32+ for a 64-bit
  prefix; that runs too, but is not the tested path.)
* The prefix is set up by `setup-prefix.sh`: 32-bit prefix, **wine-mono** in
  place of .NET Framework, and **native `gdiplus.dll`**.

## Dependencies

| what | why | install (Debian/Ubuntu) |
| --- | --- | --- |
| `dotnet` SDK ≥ 8 | compiles the sources LTO-free of Windows | `dotnet-sdk-8.0` |
| `wine` + `wine32:i386` | runs the app; the app is 32-bit | `wine wine32:i386` (needs `dpkg --add-architecture i386`) |
| `wine-mono` | .NET Framework replacement | downloaded by `setup-prefix.sh` |
| `winetricks` | installs native gdiplus | `winetricks` |
| `python3` | generates `items.props` | `python3` |
| `curl` | wine-mono download | `curl` |

`wine32:i386` is the one that bites: without it `/usr/bin/wine` silently falls
back to `wine64`, which cannot run a 32-bit image (or a 32-bit prefix).

```
sudo dpkg --add-architecture i386
sudo apt update
sudo apt install wine32:i386 winetricks
```

The user must also be able to open the laser: `sudo usermod -aG dialout $USER`
(log out / back in).

## First run

```
make build          # or let run.sh do it
./setup-prefix.sh   # prefix + wine-mono + gdiplus (one time, few minutes)
./run.sh --port /dev/ttyUSB0
```

`setup-prefix.sh` is idempotent:
`WINEPREFIX` (default `~/.wine-lasergrbl`), `WINEARCH=win32`, wine-mono picked
to match the installed Wine major version, then `winetricks -q gdiplus`, then
it primes the prefix with `wine cmd /c exit` (see *Serial ports*).

Useful knobs: `WINEPREFIX=... ./setup-prefix.sh`, `./setup-prefix.sh --force`,
`WINE_MONO_VERSION=9.0.0 ./setup-prefix.sh`, `WINEDEBUG=+comm` for serial
debugging, `./run.sh nogl` or `./run.sh swgl` to bypass the OpenGL preview.

## Serial ports

LaserGRBL talks to the board through `System.IO.Ports` → Wine's serial layer.
Inside Wine a COM port is a symlink in `$WINEPREFIX/dosdevices`:

```
ln -sfn /dev/ttyUSB0 ~/.wine-lasergrbl/dosdevices/com10    # -> use COM10
```

`run.sh --port DEVICE[:COMn]` does this for you. Without `:COMn` it maps to
**COM10**, because LaserGRBL preselects the last used port on start and COM10 is
the one it remembers; `--port /dev/ttyUSB0:COM3` overrides that.

Two traps it handles:

* Wine creates `com1..com32 -> /dev/ttyS*` defaults. If `COMx` ends up pointing
  at a device that does not exist, `CreateFile("COM10")` still *succeeds* but
  the handle has no valid fd, and every `GetCommState`/`SetupComm`/`PurgeComm`
  then fails with `ERROR_INVALID_HANDLE`. The app only sees
  `IOException: Invalid handle`, which crashes wine-mono with a native page
  fault ("Couldn't get first exception… No backtrace available" in winedbg).
  So: check `readlink ~/.wine-lasergrbl/dosdevices/com10` actually resolves to
  your device.
* A Wine *prefix update* (first start after a Wine upgrade) rewrites those
  links, undoing manual mappings. `setup-prefix.sh` primes the update once, and
  `run.sh` re-applies the mapping after the app has started. The `COMx` name is
  resolved when LaserGRBL opens the port, so remapping while it runs works —
  handy after re-plugging (or use the rename-free path: keep the symlink
  pointing at a stable `/dev/serial/by-id/...` path).

Choose the `UsbSerial` protocol (Settings → *ComWrapper Protocol*); that is the
default and the tested one. `RJCPSerial` (RJCP SerialPortStream) hangs in
`DiscardOutBuffer()` under Wine, and `Telnet` needs the optional Grbl bridge.

## What works, what doesn't

Verified on Wine 9.0 / wine-mono 9.0.0 (Intel HD 620, Mesa), with a Grbl 1.1h
board on a CH340 adapter:

* start-up, main window, GDI+ (native gdiplus), settings persistence in
  `AppData/Roaming/LaserGRBL`
* OpenGL preview: `AUTO->FBO OpenGL 4.6 … Mesa` via SharpGL/opengl32
* serial connect at 115200, `$$`, jog, status polling
* loading images/SVG, G-code generation, laser on/off

Not working / not supported inside Wine:

* `System.Management`/WMI is not implemented by wine-mono, so the CH340 driver
  probe (`GrblCore.GetCH340Version`) silently returns nothing (it is inside
  `try/catch`, purely informational).
* `Driver/CH341SER.EXE` is a Windows driver installer — useless on Linux; the
  kernel `ch341` module already provides `/dev/ttyUSB0`.
* `Autotrace/autotrace.exe` is a **native** Windows binary, not runnable as a
  .NET assembly; use potrace/`autotrace` from the distro instead if you need
  centerline tracing (which otherwise needs the 64-bit build on Windows).
* Firmware flashing via `Firmware/avrdude.exe` was not tested.
* Anything relying on the Windows shell (driver install button, update
  downloader) will fail or be a no-op.

## 64-bit build (`--win64`)

The app has features that only exist in the 64-bit build (centerline tracing),
and a 64-bit Wine needs **no `wine32:i386`, no i386 multiarch and no native
gdiplus** — a plain `wine64` creates a `win64` prefix on its own.

```
make build64                      # PE32+ -> bin/x64/Release/net48/
./setup-prefix.sh --win64         # prefix at ~/.wine-lasergrbl64
./run.sh --win64 --port /dev/ttyUSB0
```

**Wine >= 10 is required for the 64-bit build.** Wine 9.0 has a bug in
`dlls/ntdll/unix/serial.c`: `WaitCommEvent()` from a 64-bit process makes Wine
start its `wait_for_event` worker thread with a NULL argument, and the app dies
with `page fault on read access to 0x0 ... in ntdll.so wait_for_event`. Mono's
`System.IO.Ports` (the `UsbSerial`/`UsbSerial2` wrappers) calls `WaitCommEvent`,
so **every** 64-bit connection attempt crashes on Wine 9.0, while a 12-line
`WaitCommEvent` reproducer crashes just the same. Wine 10.0 returns
`ERROR_IO_PENDING` instead and mono's serial works. The 32-bit build is not
affected.

`run.sh`/`setup-prefix.sh` pick the prefix and the assembly to match the arch
(`bin/x86/...` vs `bin/x64/...`), and `LASERGRBL_ARCH=64` is equivalent to
`--win64`. The 32-bit build remains the default for development.

## Packaging / distribution

```
./package.sh                 # -> dist/LaserGRBL-7.14.1-linux-x86_64.tar.xz
./package.sh --no-mono       # ~4 MB, wine-mono downloaded on first start
```

The tarball contains the built app in the same layout as this directory, so it
is **portable**: extract anywhere and run `./run.sh`, or run `install.sh` to
install into `~/.local` (no root):

```
tar -xf LaserGRBL-7.14.1-linux-x86_64.tar.xz
cd LaserGRBL-7.14.1-linux-x86_64
./install.sh                  # ~/.local/share/lasergrbl + menu entry
lasergrbl                     # or ./run.sh --port /dev/ttyUSB0
```

* ~84 MB with the bundled `wine-mono` installer (18 MB app + 85 MB mono, xz'd),
  ~4 MB without it.
* Still needed on the target machine: `wine` **with the 32-bit loader**
  (`wine32:i386`) and, for the native `gdiplus.dll`, `winetricks`. Both are
  checked by `setup-prefix.sh`, which prints the apt line if missing.
* `run.sh` auto-detects `/dev/serial/by-id/*` (CH340/CP210x/FTDI) → COM10 when
  no `--port` is given; `--no-port` disables that.
* `gdiplus.dll` itself is **not** redistributed: it comes from a Windows
  Update package, so `winetricks gdiplus` fetches it at setup time.

### AppImage (64-bit)

```
./package-appimage.sh                 # 198 MB: bundles Wine 10.0 + wine-mono
./package-appimage.sh --system-wine   #  87 MB: uses the host's wine
./package-appimage.sh --no-mono       # wine-mono downloaded on first start
```

The result is `dist/LaserGRBL-7.14.1-x86_64.AppImage`, a single file with the
PE32+ app, `run.sh`, `setup-prefix.sh` and (by default) a relocatable
**wine64-only** Wine 10.0 build from [Kron4ek's Wine-Builds](https://github.com/Kron4ek/Wine-Builds)
plus the wine-mono installer. A `win64` prefix needs no i386 packages, so the
bundled variant runs on a machine with nothing installed:

```
./LaserGRBL-7.14.1-x86_64.AppImage                 # needs libfuse2
./LaserGRBL-7.14.1-x86_64.AppImage --appimage-extract-and-run   # or without FUSE
```

Layout inside the image: `usr/lib/wine` (bundled wine), `usr/lib/lasergrbl`
(app + scripts + `wine-mono-*.msi`), `AppRun` wires `PATH`/`WINELOADER` to the
bundled wine and points `WINEPREFIX` at
`${XDG_DATA_HOME:-~/.local/share}/lasergrbl/prefix`, so the first start creates
the prefix outside the (read-only) image and later starts reuse it.
`--port`/`--no-port` are forwarded to `run.sh` unchanged.

### Why a tarball, and what the alternatives cost

| format | size | user must install | serial device | notes |
| --- | --- | --- | --- | --- |
| **tar.xz + install.sh** (implemented) | 84 MB | `wine32:i386`, `winetricks` | direct `/dev/ttyUSB*` | no root, works on any distro, prefix created on first start |
| `.deb` | 84 MB | same | same | native integration and `apt install ./…`; easy to generate from the same staging tree; Debian/Ubuntu only |
| AppImage | 84 MB (system wine) / ~350 MB (bundled wine) | nothing (bundled variant) | direct | needs libfuse2 on Ubuntu 24.04+; a bundled Wine must be a wow64 build, and glibc/GPU driver mixing is fragile |
| Flatpak | ~400 MB | nothing | **needs `--device=all`** | best for store-style distribution + updates, but Wine inside the sandbox plus manual USB permission is a lot of friction for a device controller |
| Snap | ~400 MB | nothing | needs `serial-port` interface, manual `snap connect` | same sandbox issues as Flatpak |

Everything but the tarball also needs a **Wine runtime story**: this app is
.NET Framework/WinForms, so "self-contained" means shipping Wine *and*
wine-mono *and* a pre-created 32-bit prefix (prefixes embed absolute paths and
are ~500 MB unpacked, so first-run creation with the bundled `.msi` is the
pragmatic route). The only way to drop Wine from the dependency list is to
finish the native Avalonia port (`../LaserGRBL.Linux`), which is a much larger
project than packaging.

## Disk usage

The heavy parts are per-user Wine data, not this repository:

| what | size | can it go? |
| --- | --- | --- |
| `~/.local/share/lasergrbl/prefix` | ~750 MB | the AppImage's win64 prefix (wine-mono inside). Deleting it costs one slow first start; it is recreated from the bundled `.msi`. |
| `~/.wine-lasergrbl` / `~/.wine-lasergrbl64` | ~900 MB each | dev prefixes made by `setup-prefix.sh`. Only needed for `./run.sh`; the AppImage does not use them. Note the 64-bit dev prefix needs Wine >= 10 installed. |
| `~/.cache/winetricks` | ~540 MB | only used by `winetricks gdiplus` for the 32-bit prefix; re-downloadable. |
| `~/.cache/lasergrbl` | ~80 MB | cached Wine tarball + `appimagetool`, re-downloadable on the next `package-appimage.sh`. |
| `dist/appimage/` | ~900 MB | staging AppDir, recreated by `package-appimage.sh`. |
| `dist/*.tar.xz`, `dist/*.AppImage` | 84 MB / 215 MB | the deliverables; the tar.xz is the 32-bit-friendly one. |
| `bin/`, `obj/`, `packages/` | ~250 MB | build output + NuGet cache; `make clean` / `make distclean`. |

Useful commands:

```
rm -rf ~/.local/share/lasergrbl/prefix ~/.wine-lasergrbl64   # prefixes
rm -rf ~/.cache/winetricks dist/appimage                     # caches/staging
make distclean                                               # bin obj packages + dev prefix
# a running AppImage leaves its extraction behind only with
# --appimage-extract-and-run; a normal run uses a throw-away FUSE mount
rm -rf /tmp/appimage_extracted_*
```

## Troubleshooting

| symptom | cause / fix |
| --- | --- |
| 64-bit build: hard crash right after `Open COM10 … (UsbSerial)` with `page fault on read access to 0x0 … ntdll.so wait_for_event` | Wine < 10 bug in `WaitCommEvent` for 64-bit processes. Use Wine >= 10 (the AppImage bundles 10.0), or the 32-bit build. |
| *Couldn't get first exception… No backtrace available* | mono died in JIT code, usually right after `IOException: Invalid handle` from the serial layer. Check `readlink $WINEPREFIX/dosdevices/com10`; see *Serial ports*. |
| `System.IO.IOException: Invalid handle` in the log | `COMx` points at a nonexistent `/dev/ttyS*`. Re-run `./run.sh --port /dev/ttyUSB0`. |
| *it looks like wine32 is missing* | install `wine32:i386` and use `WINEARCH=win32`. |
| UI looks blurry/wrong in some panels | native gdiplus missing: `winetricks gdiplus`. |
| blank preview area | force the software renderer: `./run.sh nogl`. |
| app does not start at all | `WINEDEBUG=+loaddll ./run.sh 2>&1 \| tail -50`. |
| AppImage exits right after `>> creating 64-bit prefix …` | fixed: Wine cannot bootstrap into a prefix whose parent directory does not exist; `setup-prefix.sh` now does `mkdir -p "$WINEPREFIX"` first. |
| *Issue detector: System sleep/hibernation detected* | harmless Wine artifact (the uptime counter Wine reports), the job itself is unaffected. |

Logs: `~/.wine-lasergrbl/drive_c/users/$USER/AppData/Roaming/LaserGRBL/sessionlog.txt`
(also written by the Windows build).

## Files

| file | purpose |
| --- | --- |
| `LaserGRBL.Wine.csproj` | net48 SDK-style build of `../LaserGRBL` |
| `gen-items.py` | parses `../LaserGRBL/LaserGRBL.csproj` → `items.props` (generated) |
| `setup-prefix.sh` | 32-bit prefix + wine-mono + native gdiplus + priming |
| `run.sh` | port mapping + launch |
| `Makefile` | `build`, `run`, `prefix`, `clean`, `distclean` |
| `package.sh` | portable `tar.xz` + `install.sh` for distribution |
| `package-appimage.sh` | single-file 64-bit AppImage (optionally with bundled Wine) |
