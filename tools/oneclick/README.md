# CMP30HX-Setup.exe 图形安装器

`CMP30HX-Setup.exe` 是 Windows 10/11 图形安装器（使用系统自带 .NET Framework 4）。窗口打开后**不会自动安装**；先选择功能，再点“开始安装”。独立 Release exe 会在开始安装后下载配套仓库包到 `C:\ProgramData\cmp-display\work\repo-package`。首次构建仍需网络。

## 安装流程

1. 检查项目来源、自己的原厂 VBIOS 和选项，点“开始安装”。未找到 VBIOS 时会弹出文件选择框；取消后可重新选择再试。
2. 安装显示 EFI/profile，并在窗口和 `C:\ProgramData\cmp-display\work\setup-gui-<时间>.log` 显示日志。
3. 默认勾选可选的 Rommel v1.1 -> NOFLR 显示 EFI 桥接。完成后可选择“稍后重启”或主动点“立即重启”。

**组合链实验性，尚未实机重启验证。** 建议准备可靠备用显示输出/恢复方式；首次不要勾选持久化。一次性 `BootNext` 仅是下一次启动选路，不会自动撤销桥接写入的 ESP 文件、配置或计划任务。

### Rommel 选项

- **同时安装 Rommel v1.1 桥接**：默认勾选；取消后仅安装本仓库显示解锁。
- **持久化到 BootOrder**：默认不勾；不勾选时设置一次性 BootNext。
- **8 GiB ReBAR、媒体 NVDEC/NVENC、24 SM TPC、EFI 内 Gen3**：默认全部不勾选。

安装器不会把 Rommel exe 放进仓库或 Release。桥接脚本会查找本机 exe；没有时运行期从官方 v1.1.0 下载并校验 SHA-256。

桥接失败时 GUI 会明确显示“显示解锁已安装，但 Rommel 桥接失败”，请查看日志，确认失败阶段及备份后再决定是否回滚。桥接回滚（管理员 PowerShell）：

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\rommel-display\Uninstall-RommelDisplayBridge.ps1
```

此脚本回滚桥接；如要另外卸载显示方案，再运行 `scripts\uninstall_display.ps1` 并按其说明重启。

## 拖放与 VBIOS

可以将 `.rom` 文件拖到 exe 图标上，或作为首个命令行参数传入。否则安装器会搜索 exe 同目录、上级目录、桌面、文档和下载目录；未找到时弹窗选择。

## 要求和致谢

需要 NVIDIA 驱动、本卡原厂 VBIOS（已知适配版本 `90.16.58.00.21`）和网络。缺失的 Git、Python 和 Rust 工具链由显示构建脚本下载。感谢 [rommel193911](https://github.com/rommel193911-sudo/cmp30hx-unlocker)、[wen111222333](https://github.com/wen111222333/cmp30hx-display-unlock) 及[所有上游作者](../../THIRD_PARTY_NOTICES.md)。

## 构建

```powershell
C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /optimize+ `
  /target:winexe /win32manifest:app.manifest /codepage:65001 `
  /r:System.Windows.Forms.dll /r:System.Drawing.dll `
  /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll `
  /out:..\..\CMP30HX-Setup.exe CMP30HXSetup.cs
```
