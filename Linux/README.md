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

## Troubleshooting

| symptom | cause / fix |
| --- | --- |
| *Couldn't get first exception… No backtrace available* | mono died in JIT code, usually right after `IOException: Invalid handle` from the serial layer. Check `readlink $WINEPREFIX/dosdevices/com10`; see *Serial ports*. |
| `System.IO.IOException: Invalid handle` in the log | `COMx` points at a nonexistent `/dev/ttyS*`. Re-run `./run.sh --port /dev/ttyUSB0`. |
| *it looks like wine32 is missing* | install `wine32:i386` and use `WINEARCH=win32`. |
| UI looks blurry/wrong in some panels | native gdiplus missing: `winetricks gdiplus`. |
| blank preview area | force the software renderer: `./run.sh nogl`. |
| app does not start at all | `WINEDEBUG=+loaddll ./run.sh 2>&1 \| tail -50`. |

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
