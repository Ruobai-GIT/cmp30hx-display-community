# 已知差异与排查记录

本文汇总不同机器测试时遇到的典型现象与当前已知原因，避免大家重复踩坑。

## 1. `verify_display.ps1` 报 `GPU device: Unknown (problem=)`，但显卡本身没坏

上游脚本第 42～45 行用了：
```powershell
Get-PnpDevice -Class Display | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_2189' } | Select-Object -First 1
```
它**没有加 `-PresentOnly`**！如果你的显卡以前换过插槽、或者 TDR/装驱动时系统生成过历史设备记录（`CM_PROB_PHANTOM`），脚本会选中那条已经不在线的幽灵记录，从而误报 `Unknown`。
**手动核实方法（只读）**：
```powershell
$gpu = Get-PnpDevice -Class Display -PresentOnly | Where-Object { $_.InstanceId -like 'PCI\VEN_10DE&DEV_2189*' }
$gpu | Format-List Status, Problem, InstanceId
Get-PnpDeviceProperty -InstanceId $gpu.InstanceId -KeyName DEVPKEY_Device_ProblemCode
```
只要在线实例 `Status=OK`、`ProblemCode=0`，就不是 Code 43。注意：把设备筛选修好不等于视频输出成功，`Display Active` 仍要单独看。

## 2. 覆盖 ROM 已生效、EFI 日志全绿，为什么 `allOut` 是 `0xf` 而不是 `0xf00`？

样本 001 的实测状态：
- 注册表 `vbios` 覆盖哈希 = `585ecb87…`（与作者完全一致的 327,168 B 文件），`GetVbiosImage` 读回的驱动运行时镜像与它一致。
- EFI 日志包含 `HANDOFF_READY Full`、`FUSE_DISPLAY ran=true ... post_pmc=40000101`、`FUSE_DISPLAY_V2 READY`。
- 日志里的 `dis=00000001/00000000` **不是清除失败**：源码打印格式是 `pre.dis / s3_dis.val`（写前/写后），表示禁用显示的影子 fuse 从 `1` 成功写成了 `0`。
- `GSP Firmware Version: N/A`（已进入 CPU-RM legacy 模式），注册表 `EnableGpuFirmware=0`、`RmDisableGspLoad=1` 等 profile 键全部在。
- Windows QDC 能看到 4 个外部显示目标（含 `0x7102`、`0x7103` 两个 `tech=10 DP_EXT`），但 NVAPI `GetAllOutputs` 返回 `0xf`，`GetAllDisplayIds` 返回 `-207`。

### 已验证根因（2026-12-31 07:01 干净重启实证）

样本 001 在未焊接任何物理接口的条件下，于 `06:59` 通过一次性 `BootNext=Boot0003` 单独运行显示 EFI（不先跑老版 `CMP30HX.EFI`），并且**保持超频归零、开机后 0 次 TDR**，实测结果：

- NVAPI `GetAllOutputs` **返回 `0xf00`**（`Out 0x100 / 0x200 / 0x400 / 0x800`），**与作者直出成功机的输出掩码完全一致**！
- 未接显示器的 4 个口 EDID 返回 `-121`（作者机器上未接显示器的另外 3 个口也返回 `-121`，接上显示器的 `0x400` 才读到 EDID）。
- 同时驱动为 `621.47 (32.0.16.2147)`、Windows 11、PCIe Gen3 x16 满速（H2D 13.09 / D2H 13.18 GB/s）。

**因此推翻了先前“可能是 621.47 驱动不支持”的猜测**，确认 `allOut=0xf` 的根因是：
1. **开机后发生 TDR 显卡硬件重置**（样本 001 首次开机后仅 2 分钟就发生了 `21:23:51 TDR`），硬件重置把 EFI 临时写入的显示引擎解锁状态清掉，退回到 `0xf`。
2. **默认 `BootOrder` 第一位是老版 `CMP30HX.EFI`** 且自动重挂显示 EFI 的计划任务被禁用，导致正常重启时根本没有执行显示 EFI。

**给测试者的实操建议**：
- 测试前把显卡超频全部还原（核心/显存 +0），避免开机后 FurMark 或高负载触发 TDR。
- 确认本次启动实际执行的是显示 EFI（检查 ESP 上 `\EFI\40HX\LOGS\` 最新日志时间戳是否为本次开机时间，且含 `HANDOFF_READY Full`）。
- 把显示 EFI（`Boot0003`，`\EFI\30HX\BOOTX64.EFI`）放在 `BootOrder` 第一位，第二项放 Windows Boot Manager（`Boot0000`）兜底；不要串行跑两套 EFI。
- 完成这些后如果 `allOut=0xf00` 仍未接显示器时报 `conn=0x0` / `Display Attached: No` 是正常的，下一步焊接 DP 物理接口并补齐 HPD/AUX 外围阻容即可验证实际出图。

## 3. PCIe 掉回 Gen1（显示为 1.0）与 TDR

- 30HX 驱动加载后默认链路在 Gen1，靠 SYSTEM 启动任务 `CMP30HX-Gen3Speed` 训练到 Gen3。
- 如果发生 **TDR 显卡重置（`nvlddmkm` Event ID 14 / 153，`UCodeReset TDR`）**，PCIe 链路会重新协商回默认 Gen1，之后保持 Gen1 不动。
- 运行 `CMP30HX-Gen3Set.exe --gen 3 --wait 30`（管理员）可重新拉回 Gen3；从 Gen2 状态调用可能返回 `0x40 INVALID_STATE`，需重启恢复。
- 若在负载或 OpenGL（如 FurMark）下频繁 TDR，先恢复显卡超频偏移（核心/显存归零）、关闭 FurMark，排除超频不稳对显示初始化和链路的干扰。

## 4. 风险红线

- 本机此前测试发现，超频偏移（核心 +210 / 显存 +400）在 FurMark OpenGL 负载下会触发驱动崩溃与 TDR 重置；验证显示时请保持默认频率。
- 不要设置上游明确警告的高风险注册表项（`RmDisableSec2`、`RMDisableAcr` 等）。
