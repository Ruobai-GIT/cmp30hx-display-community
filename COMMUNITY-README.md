# CMP 30HX Display Community（社区测试与反馈仓库）

> **上游来源（原创方案作者）**：[`wen111222333/cmp30hx-display-unlock`](https://github.com/wen111222333/cmp30hx-display-unlock)
> 本仓库基于上游提交 `4bdadd3` 建立，**不是原创破解作者本人仓库**，目的是给有不同品牌/批次 **CMP 30HX**、不同主板、不同 Windows 版本的同学提供一个**统一报告格式、对照测试条件和汇总结果**的地方。
> 本仓库保留上游 GPL-2.0 许可证，并明确致谢原作者以及 `cmpunlocker` 等上游项目（见 `THIRD_PARTY_NOTICES.md` 和 `licenses/`）。

---

## 目前 100% 确认的结论 vs 未确认的结论

### 已经确认
1. **纯软件方案可工作**：作者用 **华硕 CMP 30HX（`10DE:2189`，子系统 `1043:8805`，VBIOS `90.16.58.00.21`）**，在 **MSI H81M-E33 / Windows 10 22H2 / 驱动 621.72（`32.0.16.2172`）** 上，**真实点亮了板载 DisplayPort J1 口**，显示器为 `P2710R-PRO`，分辨率 **2560×1440 @ 120 Hz**，`nvidia-smi` 显示 `Display Attached: Yes` / `Display Active: Enabled`（实测记录见 [`docs/evidence/final-verify.txt`](docs/evidence/final-verify.txt)）。
2. **EFI 不碰 FLR 也能过 Code 43**：关键在于把 Booter 暂存窗口 `IMAGE_BYTES` 缩到 `2 MiB`，避开 Windows 驱动 ACR 代码落点。
3. **PCIe Gen3 x16 可以跑满**：通过开机任务调用 `CMP30HX-Gen3Set.exe` 发 `SET_PCIE_SPEED(3)`，CUDA 实测带宽约 12～13.4 GB/s（`nvidia-smi` 显示的 `PCIe Generation Current: 1` 在本卡上是误报，以带宽测试为准）。

### 尚未确认（社区测试重点）
1. **非华硕板卡 / 不同 VBIOS 版本是否兼容**：非 `90.16.58.00.21` 的原厂 VBIOS 会被构建脚本直接拒绝（有固定 SHA 校验），请勿强行改脚本套用。
2. **Windows 11 + 驱动 621.47 为什么没出 `0xf00`**：在 B550 主板 + Win11 + 驱动 `621.47 (32.0.16.2147)` 上，VBIOS 覆盖、EFI 显示初始化、GSP 关闭均已生效，Windows QDC 也能枚举出 `DP_EXT`（`0x7102/0x7103`），但 NVAPI `GetAllOutputs` 返回的是 **`0xf`（不是参考成功的 `0xf00`）**，`GetAllDisplayIds` 返回 `-207`。目前还不能断定是：
   - 驱动版本差异（621.47 vs 621.72），
   - 还是 **物理 DP 接口（及 HPD/AUX 周边电阻电容）尚未焊接**导致驱动没有把这些口归为有效外部连接器。
   （详见 [`community/KNOWN-ISSUES.md`](community/KNOWN-ISSUES.md)）

---

## 如何参与测试

### 开始前请确认（硬性条件）
- 显卡型号是 **CMP 30HX**（设备 ID `PCI\VEN_10DE&DEV_2189`）。
- 先确认主板有可靠的亮机/恢复途径（核显或另一张亮机卡），**不要把唯一显示输出押在未验证的 30HX 上**。
- 准备好自己的原厂 VBIOS 备份（例如用 GPU-Z 的 Save BIOS 功能）。
- 若 VBIOS 版本不是 `90.16.58.00.21`，请不要强刷或强装，只开 Issue 报告你的硬件规格即可。
- **阅读安全红线**：不要设置 `RmDisableSec2` / `RMDisableAcr` / `RmAllowPrivSecDisabled` / `RmDisableFsp` / `RmDisableGsp` 这些注册表键（上游实测导致蓝屏循环）；上游方案本身**不刷 SPI、不写 OTP 熔丝**。

### 安装与自检
按照上游原始脚本和说明操作（见根目录 [`README.md`](README.md) 与 `scripts/README.md`）：
- [Releases](https://github.com/Ruobai-GIT/cmp30hx-display-community/releases) 提供 `CMP30HX-Setup.exe`（点“开始安装”后下载配套包）和 `CMP30HX-Setup-Package.zip`（完整包，首次构建仍需联网）。
- [组合图形版](tools/oneclick/) 默认勾选 Rommel v1.1 桥接，尚未实机重启验证。首次保持持久化和额外功能关闭：一次性 `BootNext` 只控制下次启动，不会自动还原文件和系统配置。取消桥接或使用 `OneClick-Install.cmd` 则只安装显示方案。
- 如已安装桥接，先按下文回滚桥接；若还要卸载显示方案，再运行：
  ```powershell
  powershell -ExecutionPolicy Bypass -File .\scripts\uninstall_display.ps1
  ```
  然后重启电脑。

#### 可选：叠加 Rommel CMP 30HX Unlocker v1.1

如果想同时使用第三方 [rommel193911-sudo/cmp30hx-unlocker](https://github.com/rommel193911-sudo/cmp30hx-unlocker)
（作者 **rommel193911**，PCIe Gen3 / 视频引擎 / ReBAR / TPC 易失解锁）和本仓库的 NOFLR
显示解锁，可使用 [`tools/rommel-display/`](tools/rommel-display/) 的桥接脚本。**本仓库不包含
也不分发 Rommel 二进制**，脚本会在运行时校验官方 `CMP30HXUnlocker-v1.1.exe` 的 SHA-256。

```powershell
# 只读预览（不改 ESP/注册表/任务/NVRAM）
powershell -ExecutionPolicy Bypass -File .\tools\rommel-display\Install-RommelDisplayBridge.ps1 `
    -PlanOnly -UnlockerExe <path>\CMP30HXUnlocker-v1.1.exe -EspDrive R:
# 一次性 BootNext 测试
powershell -ExecutionPolicy Bypass -File .\tools\rommel-display\Install-RommelDisplayBridge.ps1 `
    -UnlockerExe <path>\CMP30HXUnlocker-v1.1.exe -EspDrive R:
# 回滚
powershell -ExecutionPolicy Bypass -File .\tools\rommel-display\Uninstall-RommelDisplayBridge.ps1 -EspDrive R:
```

默认只设一次性 `BootNext`，不会覆盖 `BootOrder`；确认正常后再考虑 `-PersistInBootOrder`。
默认关闭 Rommel 的 `tu116-*.txt`（原因、全部开关和限制见
[`tools/rommel-display/README.md`](tools/rommel-display/README.md)）。

### 提交测试结果（最重要！）
1. 运行只读采集脚本（**不会修改系统/显卡/EFI/注册表**）：
   - 双击 `community\Collect-DisplayReport.cmd`，或执行：
     ```powershell
     python community\collect_display_report.py
     ```
2. 脚本会在你的**桌面**生成一个 `cmp30hx-report-时间.zip`，并在屏幕打印一段 Markdown 摘要。
   - 脚本**只采集只读信息**：在线 PnP 设备状态、nvidia-smi 显示字段、注册表 `vbios` 覆盖的 **SHA-256 哈希（不导出 ROM 文件）**、NVAPI 输出掩码、Windows QDC 显示目标列表、Gen3 带宽测试和 EFI 日志文本（仅在盘符已存在时读取，不自动挂载盘符）。
   - 脚本**自动脱敏**：隐藏你的 Windows 用户名、GPU 序列号和 UUID。
3. 去本仓库 **Issues → New Issue → 测试反馈**，粘贴这段摘要，并按模板补充以下信息：
   - 显卡品牌、PCB 版本、子系统 ID（例如 `1043:8805`）
   - **物理 DP / DVI 接口是否已焊接？焊点周边电阻/电容是否齐全？**（强烈建议附接口焊点正反面清晰照片）
   - 显示器接在哪个口、型号、分辨率
   - 实际现象：Code 43 与否、是否蓝屏/TDR、`Display Active` 状态、画面是否正常

---

## 已收集样本进度表

| 编号 | 显卡 / 子系统 | 主板 / 系统 | 驱动版本 | DP 接口物理状态 | 结果摘要 | 报告链接 |
|---|---|---|---|---|---|---|
| 上游基准 | ASUS CMP 30HX (`1043:8805`) | MSI H81M-E33 / Win10 22H2 | 621.72 (`32.0.16.2172`) | **已焊接 DP J1** + 接 P2710R-PRO | ✅ 2K@120Hz 直出成功，`allOut=0xf00` | 上游 `docs/evidence/final-verify.txt` |
| 001 | ASUS CMP 30HX (`1043:8805`) | ASUS TUF B550M-PLUS / Win11 26300 | 621.47 (`32.0.16.2147`) | **未焊接 DP 接口** | ✅ 干净跑显示 EFI 且无 TDR 后 `allOut=0xf00`（同成功机掩码），Gen3 13+ GB/s；待焊接口接显示器实测出图 | [`community/reports/sample-001-asus-win11-621.47.md`](community/reports/sample-001-asus-win11-621.47.md) |

## 安全与隐私红线（请勿往仓库或 Issue 上传）
- ❌ 完整的原厂 VBIOS `.rom` 文件（含板卡 EEPROM/序列号区域）或 `.efi` 二进制
- ❌ 整个显示类的 `.reg` 导出文件（可能包含其他设备信息）或 `bcdedit /export` / NVRAM 原始二进制
- ❌ 未脱敏的 GPU 序列号、主板序列号、MAC 地址、个人用户名路径或账号密码/Token
- ✅ 只发采集脚本输出的摘要和压缩包（或只贴 Markdown 文本），硬件照片注意遮住标签序列号。
