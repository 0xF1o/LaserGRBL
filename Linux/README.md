# LaserGRBL on Linux (64-bit, Wine + AppImage)

Runs the upstream WinForms LaserGRBL plus this fork's changes on Linux, as a
single-file AppImage. **The Linux build and run path is the AppImage.**

`make` (no target) builds it, `make run` builds and launches it. The bare
`bin/.../LaserGRBL.exe` is only an intermediate used by the packaging script;
do not run it with a system Wine.

Prebuilt artefacts (this fork is
[0xF1o/LaserGRBL-linux](https://github.com/0xF1o/LaserGRBL-linux)):

```
https://github.com/0xF1o/LaserGRBL-linux/releases
```

```sh
cd Linux
make                                # = make appimage
./dist/LaserGRBL-*-x86_64.AppImage # or: make run
```

`make appimage` produces `dist/LaserGRBL-<version>+linux.<n>-x86_64.AppImage`
and, from the same build, `dist/LaserGRBL-<assembly version>+net48.<n>-win64.zip`
(e.g. `LaserGRBL-7.14.1+net48.20-win64.zip`) for Windows users. The Windows
archive uses `<assembly version>+net48.<n>` instead of the fork's
`+linux.<n>` package version.

The prefix is created with the **AUTO** renderer, which selects FBO on the
Mesa/Intel setup we test on. DIB (`--graphics dib`) was observed to render the
main preview black there, and GDI is available as a fallback. Change it per run
with `--graphics auto|gdi|dib|fbo` or permanently in **Settings → Graphic Mode**.

The AppImage is the only supported way to run the app. `make build` exists
because the packaging script needs it; `make run-dev` is a diagnostic escape
hatch and requires a system Wine **>= 10** (Wine 9 crashes on connect):

```sh
make build
make run-dev ARGS="--port /dev/ttyUSB0"   # system Wine >= 10 only
```

`../LaserGRBL` is part of this fork: the Linux fixes (raster threshold fallback,
SVG importer resource names, ...) live there and are shared with the Windows
build.

## Why 64-bit, and why Wine >= 10

* The app's **centerline tracing** only exists in the 64-bit build
  ("Centerline tracing is available only on 64bit OS" in the upstream FAQ).
* A `win64` prefix needs **no `wine32:i386`**, no i386 multiarch and no
  `winetricks`/native gdiplus: the app is PE32+, so the 32-bit
  `gdiplus.dll` from winetricks would never be loaded.
* **Wine 9 cannot do this**: `WaitCommEvent()` from a 64-bit process makes Wine
  start its `wait_for_event` worker with a NULL argument
  (`dlls/ntdll/unix/serial.c`), and the app dies with

  ```
  Unhandled exception: page fault on read access to 0x0 in 64-bit code
  => 0x... in ntdll.so (+0x3961c)   <wait_for_event>
     3961c: mov (%rdi),%rdi
  ```

  Mono's `System.IO.Ports` — the app's serial layer — calls `WaitCommEvent`, so
  *every* connection attempt crashes. A 12-line reproducer (CreateFile +
  SetCommMask + WaitCommEvent) crashes identically, i.e. it is a Wine bug.
  Wine 10.0 returns `ERROR_IO_PENDING` and everything works, which is why the
  AppImage bundles **Wine 10.0**.

## The AppImage

`make appimage` (or `./package-appimage.sh`) produces
`dist/LaserGRBL-<version>-x86_64.AppImage`, ~215 MB, containing:

| path in image | content |
| --- | --- |
| `usr/lib/lasergrbl/bin/Release/net48/` | the app, `LaserGRBL.exe` (PE32+), satellite translations |
| `usr/lib/lasergrbl/{run.sh,setup-prefix.sh,kill.sh,wine-mono-*.msi}` | launcher, prefix setup, stuck-window killer, wine-mono installer |
| `usr/lib/wine/` | relocatable wine64-only **Wine 10.0** (Kron4ek build) |
| `AppRun`, `usr/bin/lasergrbl`, `*.desktop`, icons | desktop integration |

`bin/Release/net48/` also contains the tiny `SetGraphicMode.exe` helper, which
`setup-prefix.sh` runs once to seed the renderer and `run.sh --graphics` reuses.

`AppRun` puts the bundled wine first in `PATH`, points `WINEPREFIX` at
`${XDG_DATA_HOME:-~/.local/share}/lasergrbl/prefix` and execs `run.sh`, so the
image stays read-only:

* first start creates the prefix (~500 MB) and installs wine-mono into it,
* later starts reuse it,
* `--port`, `--no-port`, `nogl`, … are forwarded to `run.sh` unchanged.

No FUSE2? Use `./LaserGRBL-*.AppImage --appimage-extract-and-run`.

## Windows build

The Linux build compiles the same `net48`/x64 PE that runs on Windows, so
packaging always emits both artefacts:

| artefact | for |
| --- | --- |
| `dist/LaserGRBL-<version>-x86_64.AppImage` | Linux, bundles Wine 10 + wine-mono |
| `dist/LaserGRBL-<assembly version>+net48.<n>-win64.zip` | Windows x64, requires .NET Framework 4.8 |

The zip contains the app, config, satellite translations, `Autotrace/`,
`Firmware/`, `Driver/`, `Sound/`, the data files and the required
`System.*.dll` dependencies. It excludes `SetGraphicMode.*` (Linux helper),
`*.pdb`, and includes a `VERSION.txt` with the fork version and source commit.
The version string is the same as the AppImage so mismatched artifacts are
obvious.

## Serial ports

LaserGRBL talks to the board through `System.IO.Ports` → Wine's serial layer.
Wine only exposes **COM ports**; the Wine-hosted app cannot open
`/dev/ttyUSB0` directly. The mapping lives in `$WINEPREFIX/dosdevices`:

```
ln -sfn /dev/ttyUSB0 ~/.local/share/lasergrbl/prefix/dosdevices/com10   # COM10
```

`run.sh` detects the host devices and maps each one to its own COM port, so you
are not tied to a single hard-coded COM10:

* it scans `/dev/serial/by-id/*` (stable names, CH340/CP210x/FTDI), then
  `/dev/ttyUSB*` and `/dev/ttyACM*`, de-duplicating by real device,
* maps them in order to **COM10, COM11, …** (one COM per device),
* `./run.sh --list-ports` prints the mapping without creating a prefix or
  launching the app,
* `--port DEVICE[:COMn]` pins one device (COM10 by default),
* `--no-port` leaves the mapping alone and shows Wine's unfiltered COM list.

Example:

```sh
$ ./run.sh --list-ports
>> COM10 -> /dev/ttyUSB0 (select COM10 in LaserGRBL)
>> COM11 -> /dev/ttyACM0 (select COM11 in LaserGRBL)
```

LaserGRBL's connection and firmware pickers show only the ports mapped by the
launcher, not Wine's unused default COM entries. If no device was detected,
the list is empty. This filter is local to LaserGRBL and does not change what
other Wine apps see. It uses the launch-time scan, so plug in a new device
before starting the AppImage. The mapping is re-applied once the app is up,
because Wine rewrites `com1..com32` during prefix updates.

Two Wine traps remain:

* Wine creates `com1..com32 -> /dev/ttyS*` defaults and rewrites them during a
  prefix update. If `COMx` ends up on a device that does not exist,
  `CreateFile("COMx")` still *succeeds* but the handle has no valid fd, so
  `GetCommState`/`SetupComm`/`PurgeComm` fail with `ERROR_INVALID_HANDLE` and
  the app only sees `IOException: Invalid handle` (which then crashes
  wine-mono). `run.sh` maps the detected devices before launch and again after
  the app has started; the COM name is resolved when the port is opened, so a
  remap while the app runs is effective — handy after re-plugging.
* Wine 9 crashes on the first `WaitCommEvent` (see above); use the AppImage or
  Wine >= 10.

The user must be allowed to open the device: `sudo usermod -aG dialout $USER`
(re-login afterwards).

## Versioning

Upstream's Windows build is **7.14.1** and the project is dormant, so the fork
identifies itself in the *package* version and leaves the assembly version
alone:

```
package version:  7.14.1+linux.20      <- LaserGRBL-7.14.1+linux.20-x86_64.AppImage
windows version:  7.14.1+net48.20      <- LaserGRBL-7.14.1+net48.20-win64.zip
assembly version: 7.14.1               <- what the app shows (log, splash, crash reports)
```

* generated by `./version.sh` = `<AssemblyVersion from ../LaserGRBL/AssemblyInfo.cs>+linux.<commits>`,
* `<commits>` = commits since the upstream tip we forked from
  (`git rev-list --count $(git merge-base HEAD origin/master)..HEAD`); override
  the whole string with `VERSION_OVERRIDE=…` (e.g. `7.14.1+linux.rc1`),
* used for the AppImage filename, `X-AppImage-Version` in the `.desktop` file,
  and any future `.deb`/release asset name,
* the assembly version is **not** touched, so the in-app version stays 7.14.1
  and a Windows build from this tree uses the same fork sources.

Notes: `UrlManager.UpdateMain/UpdateMirror` are `null` in this source, so the
*upstream* updater never runs (it would download and launch a Windows setup,
which cannot replace a running AppImage); a `+linux.N` suffix is legal in
AppImage filenames (and in SemVer/Debian-style package versions) but *not* in a
.NET assembly version, which is why it stays package-only.

## Update check (notify only)

The build writes the package version next to the exe (`VERSION.txt`), and
`LaserGRBL/AutoUpdate/ForkUpdate.cs` compares it with the releases of
`0xF1o/LaserGRBL-linux` (GitHub releases API). It **only notifies**: the dialog
offers to open the release page, nothing is downloaded or installed. The
Windows zip carries the same file (`7.14.1+net48.N`) and uses the same check.

* startup: checked when *? → Auto update → Enable auto update* is on (the
  default); a build without `VERSION.txt` (e.g. `make run-dev` of an
  uncommitted tree) skips the check instead of nagging,
* *? → Auto update → Check now* always reports (including "you have the most
  updated version" and network errors),
* *Notify minor changes* / *Notify pre-release* control whether a new build
  counter only (7.14.1+linux.30 → .31) and pre-releases are announced,
* both artefacts must carry the same counter, which is why the zip is built from
  the same tree and the marker is skipped in its own VERSION.txt.

Because the number is derived from `HEAD`, the release artefact must be built
from the **committed** tree — the counter of a build made with uncommitted
changes still refers to the last commit:

```
git commit -am "..."        # or merge the release PR
make appimage               # -> dist/LaserGRBL-<version>-x86_64.AppImage
./version.sh                # must print the version in that filename
git tag -a "v$(./version.sh)" -m "Linux build"
```

Tag releases to match, but use `-linux.<n>` in the **tag** instead of `+` (a `+`
is percent-encoded in GitHub URLs: `/releases/tag/v7.14.1%2Blinux.13`):

```
V=$(./version.sh)                       # 7.14.1+linux.17
git tag -a "v${V/+linux/-linux}" -m "Linux build ${V#*linux.}"
git push fork "v${V/+linux/-linux}"
gh release create "v${V/+linux/-linux}" dist/LaserGRBL-$V-x86_64.AppImage \
    dist/LaserGRBL-$V-x86_64.AppImage.sha256 --repo 0xF1o/LaserGRBL-linux
```

If you'd rather have the app itself show a fork version, bump
`AssemblyVersion` in `../LaserGRBL/AssemblyInfo.cs`: LaserGRBL displays
`CurrentVersion.ToString(3)`, i.e. major.minor.build, so a revision component or
a `+suffix` would be invisible in the UI.

## How the build works

| file | purpose |
| --- | --- |
| `LaserGRBL.Wine.csproj` | SDK-style `net48` project, `PlatformTarget=x64`, so `dotnet` can build it on Linux; .NET Framework **reference assemblies come from NuGet**. `System.Resources.Extensions` + `GenerateResourceUsePreserializedResources` are needed because dotnet's `GenerateResource` cannot use `BinaryFormatter` for the images/icons in the `.resx` files. |
| `gen-items.py` | writes `items.props` from `../LaserGRBL/LaserGRBL.csproj`. That project lists all 748 `.cs` / 434 `.resx` files explicitly and a few `.cs` files on disk are deliberately *not* compiled, so globbing would not reproduce the Windows build. `Link` metadata keeps the embedded-resource names (two converters share a resx name) and the output layout. |
| `setup-prefix.sh` | `WINEARCH=win64` prefix + wine-mono (from a bundled `.msi` when present), then primes the prefix once. |
| `run.sh` | port mapping + launch. |
| `package-appimage.sh` | builds both artefacts: stages/squashes the AppImage and writes the Windows zip. |
| `kill.sh` | terminates a stuck instance (`wineserver -k` on its prefix). |
| `tools/SetGraphicMode` | helper the scripts use to write the renderer setting (`--graphics`, prefix default). |
| `tools/wprobe` | dev helper to inspect/drive the running app from inside Wine (`list`, `children`, `click`, `hung`, `close`). |
| `Makefile` | `all`/`appimage`/`run` (supported path), `build` for packaging, `run-dev`/`prefix` for diagnostics. |

Dependencies: `dotnet-sdk-8.0`, `wine` (>= 10 for the 64-bit app; the AppImage
brings its own), `python3`, `curl`, `libfuse2` for running the AppImage, and
`mksquashfs`+`appimagetool` are handled by the packaging script.

## What works, what doesn't

Verified with Wine 10.0 / wine-mono 9.4.0, Mesa OpenGL, and a Grbl 1.1h board
on a CH340 adapter: start-up, main window, GDI+, OpenGL preview
(`AUTO->FBO OpenGL 4.6 … Mesa` via SharpGL), `COM10` connection at 115200
(`Machine status [Idle]`), image/SVG import, G-code generation, jog, settings
persistence.

Not working under Wine:

* `System.Management`/WMI is not implemented by wine-mono → the CH340 driver
  version probe (`GrblCore.GetCH340Version`) returns nothing (inside
  `try/catch`, informational only).
* `Driver/CH341SER.EXE` is a Windows driver installer, useless on Linux (the
  kernel `ch341` module already provides `/dev/ttyUSB0`).
* `Autotrace/autotrace.exe` is a **native** Windows binary → use distro
  potrace/autotrace if you need centerline tracing.
* Firmware flashing via `Firmware/avrdude.exe` untested.

## Troubleshooting

| symptom | cause / fix |
| --- | --- |
| crash right after `Open COM10 … (UsbSerial)` with `page fault … ntdll.so wait_for_event` | Wine 9. Install Wine >= 10 or use the AppImage (bundles 10.0). |
| `System.IO.IOException: Invalid handle` / instant crash on connect | `COMx` points at a nonexistent `/dev/ttyS*`. Re-run with `--port /dev/ttyUSB0`, check `readlink $WINEPREFIX/dosdevices/com10`. |
| AppImage exits right after `>> creating 64-bit prefix …` | fixed in `setup-prefix.sh` (`mkdir -p` before `wineboot`); if it still happens run it manually with `WINEDEBUG=`. |
| blank/black preview | `./LaserGRBL-*.AppImage nogl` (GDI renderer). |
| nothing at all | `WINEDEBUG=+loaddll ./LaserGRBL-*.AppImage 2>&1 \| tail -50`. |
| window frozen / cannot close | `./kill.sh` (AppImage prefix) or `./kill.sh --prefix ~/.wine-lasergrbl64` (dev). It runs `wineserver -k` with the wineserver of the *running* instance, then falls back to `TERM`/`KILL` on the PE process (matched by `argv[0]`, so it never hits your shell). |
| *Issue detector: System sleep/hibernation detected* | harmless Wine artifact. |

Logs: `<prefix>/drive_c/users/$USER/AppData/Roaming/LaserGRBL/sessionlog.txt`.

## Raster import

Opening a raster image produced the *Import Raster Image* dialog with a blank
preview and **Next disabled forever**; the main preview stayed black too. It was
neither a hang nor the renderer:

* `Wine`'s `gdiplus` has never implemented `GdipSetImageAttributesThreshold`
  (still `FIXME`/`return NotImplemented` in `dlls/gdiplus/imageattributes.c`,
  also in master),
* `LaserGRBL.RasterConverter.ImageTransform.Threshold()` calls
  `ImageAttributes.SetThreshold()` unconditionally, mono turns the
  `NotImplemented` status into `NotImplementedException`,
* `ImageProcessor.CreatePreview()` catches every exception into
  `Debug.WriteLine` (compiled out in Release), so the failure is silent:
  `PreviewReady` never fires, so the dialog keeps its `Next` button disabled
  (`wprobe children` confirmed `enabled=False`) and no preview is drawn.

The old 32-bit setup worked because it used **Microsoft's gdiplus.dll**
(`winetricks gdiplus`), which implements the call.

This fork handles it in `ImageTransform.Threshold()`: it skips the
`ImageAttributes` work when `apply == false`, and if `SetThreshold()` throws
`NotImplementedException` it falls back to a per-pixel `LockBits` threshold
(`ThresholdInPlace`). So the same binary works with Wine's builtin gdiplus, no
Microsoft DLL needed.

### Does this change the Windows build?

No. On Windows `ImageAttributes.SetThreshold()` works, so the `try` branch runs
the original code path unchanged; the fallback is never reached. The only real
differences are that the `ImageAttributes` object is now disposed and that
`apply == false` no longer touches it at all (same pixels, fewer calls).

## Disk usage

Per-user Wine data dominates; the repository only holds the build (~210 MB
with `packages/`) and the staged AppDir (~900 MB while packaging).

| what | size | can it go? |
| --- | --- | --- |
| `${XDG_DATA_HOME:-~/.local/share}/lasergrbl/prefix` | ~750 MB | the AppImage prefix. Deleting it costs one slow first start (recreated from the bundled `.msi`). |
| `~/.wine-lasergrbl64` | ~850 MB | the dev prefix from `make run`; not used by the AppImage. |
| `~/.cache/lasergrbl` | ~80 MB | cached Wine tarball + `appimagetool` for rebuilds. |
| `dist/appimage/` | ~900 MB | staging AppDir, recreated by `make appimage`. `make clean` does not remove it; `rm -rf dist/appimage`. |
| `dist/*.AppImage` | ~215 MB | the deliverable. |

```
rm -rf ~/.local/share/lasergrbl/prefix dist/appimage   # prefix + staging
make distclean                                        # bin obj packages + dev prefix
rm -rf /tmp/appimage_extracted_*                       # only after --appimage-extract-and-run
```
