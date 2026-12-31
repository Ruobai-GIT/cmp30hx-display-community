# CMP30HX-Setup.exe (double-click GUI installer)

`CMP30HX-Setup.exe` (repository root) is the "open and go" installer for the
CMP 30HX display unlock. It is built from `CMP30HXSetup.cs` + `app.manifest`
with the built-in .NET Framework 4 C# compiler (no SDK, no extra runtime).

> **Releases 下载版**：GitHub Releases 里的 `CMP30HX-Setup.exe` 是**独立可运行版**。
> 如果把它单独下载到任意文件夹（旁边没有 `scripts\build_and_install.ps1`），双击后它会自动下载
> `CMP30HX-Setup-Package.zip`（或仓库 main 源码包）到
> `C:\ProgramData\cmp-display\work\repo-package` 并继续安装；不需要先手动 clone 仓库。
> 离线或需要固定版本时，请下载同一个 Release 的 `CMP30HX-Setup-Package.zip`，解压后双击里面的
> `CMP30HX-Setup.exe`。

## What it does when you double-click it

1. UAC prompt (`requireAdministrator` manifest).
2. Finds a stock CMP 30HX VBIOS dump automatically: `*30hx*.rom` /
   `*30hx*.bin` / `*90.16.58*.rom` next to the exe, in the parent folder,
   Desktop, Documents (recursive) or Downloads; override/variant/backup names
   are skipped. If none or several are found, a file dialog opens.
3. Runs `scripts\build_and_install.ps1 -StockVbios <file>` with the output
   streamed into the window (and to
   `C:\ProgramData\cmp-display\work\setup-gui-<timestamp>.log`).
4. On success shows a green summary with buttons **立即重启 / 稍后重启**; on
   failure shows the exit code, common causes and a button to open the log.

You can also drag a `.rom` file onto `CMP30HX-Setup.exe` (or pass it as the
first argument) to skip the auto-search.

## Requirements (same as the script)

Windows 10/11 with .NET Framework 4.x (built in), internet access, NVIDIA
driver installed, and a CMP 30HX (`10de:2189`, stock VBIOS `90.16.58.00.21`)
with its own VBIOS dump.  **Git and Python 3 do not need to be preinstalled**:
if missing, `build_and_install.ps1` downloads PortableGit (git-for-windows
GitHub release) and the Python 3.12.10 embeddable package into
`C:\ProgramData\cmp-display` (`PortableGit\`, `python\`); the Rust GNU UEFI
toolchain is installed via rustup when missing; `nv-uefi-unlocker` and crates
are downloaded on first run.

## Build

```powershell
C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /optimize+ ^
  /target:winexe /win32manifest:app.manifest /codepage:65001 ^
  /r:System.Windows.Forms.dll /r:System.Drawing.dll ^
  /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll ^
  /out:..\..\CMP30HX-Setup.exe CMP30HXSetup.cs
```

Tested on the test machine (2026-12-30): double-click -> auto-picked
`30hx-stock-90.16.58.00.21.rom` -> full build + install in ~40 s ->
`VERIFICATION: PASS`, log `setup-gui-*.log` contains `INSTALL COMPLETE`.
