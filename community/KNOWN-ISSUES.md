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

**当前两种待证伪假设**：
- H1：驱动版本差异（621.47 / Win11 vs 621.72 / Win10）导致 DCB 外部连接器识别路径不同。注意 `621.72` 在 NVIDIA 公版 CDN 标准路径上不存在，疑似 Windows Update / OEM 渠道版本，暂不建议使用来路不明的第三方安装包。
- H2：DP 物理连接器及周边 HPD/AUX/I2C 电路未焊接，使驱动热插拔/端口探测时把这些口降级处理。参考机 `allOut=0xf00` 中未接显示器的另外 3 个口也在列表里，因此 `0xf` 与 `0xf00` 的差异**不能简单用“没接显示器”解释**。

## 3. PCIe 掉回 Gen1（显示为 1.0）与 TDR

- 30HX 驱动加载后默认链路在 Gen1，靠 SYSTEM 启动任务 `CMP30HX-Gen3Speed` 训练到 Gen3。
- 如果发生 **TDR 显卡重置（`nvlddmkm` Event ID 14 / 153，`UCodeReset TDR`）**，PCIe 链路会重新协商回默认 Gen1，之后保持 Gen1 不动。
- 运行 `CMP30HX-Gen3Set.exe --gen 3 --wait 30`（管理员）可重新拉回 Gen3；从 Gen2 状态调用可能返回 `0x40 INVALID_STATE`，需重启恢复。
- 若在负载或 OpenGL（如 FurMark）下频繁 TDR，先恢复显卡超频偏移（核心/显存归零）、关闭 FurMark，排除超频不稳对显示初始化和链路的干扰。

## 4. 风险红线

- 本机此前测试发现，超频偏移（核心 +210 / 显存 +400）在 FurMark OpenGL 负载下会触发驱动崩溃与 TDR 重置；验证显示时请保持默认频率。
- 不要设置上游明确警告的高风险注册表项（`RmDisableSec2`、`RMDisableAcr` 等）。
