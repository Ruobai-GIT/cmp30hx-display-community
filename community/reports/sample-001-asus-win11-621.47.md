# 样本 001：ASUS CMP 30HX / ASUS TUF B550M-PLUS / Windows 11 / 驱动 621.47

### CMP 30HX 显示解锁测试反馈（只读采集）

- **系统 / 主板**：Microsoft Windows 11 专业版 (Build 26300) ｜ 主板 ASUSTeK TUF GAMING B550M-PLUS (WI-FI) ｜ BIOS 3645 ｜ PCIe 带宽实测 H2D 13.09 GB/s / D2H 13.38 GB/s（Gen3 x16）
- **nvidia-smi**：Display Attached=`No`，Display Active=`Disabled`，VBIOS=`90.16.58.00.21`，GSP Firmware=`N/A`
- **NVAPI 输出掩码**：`allOut=0xf`，`conn=0x0`，`active=0x0`（参考成功值为 `allOut=0xf00`；`GetAllDisplayIds` 返回 `-207`）
- **显示适配器（在线实例，忽略幽灵历史设备）**：
  - `NVIDIA GeForce GTX 1660 SUPER`（实际为 30HX，`PCI\VEN_10DE&DEV_2189&SUBSYS_88051043`）状态 `OK`，`ProblemCode=0`（无 Code 43），驱动 `32.0.16.2147`（`oem1.inf`）
  - `AMD Radeon R7 200 Series` 状态 `OK`（亮机卡）
  - `GT Virtual Display Adapter` 状态 `OK`（当前唯一挂载显示器的适配器）
- **VBIOS 注册表覆盖**：当前生效类键 `0004` 下 `vbios` 大小 `327168` B，SHA-256 `585ecb871016a4f02d64bb7e16bd32ce2f260115bb197c89af4fdc93ecba24cd`（与上游成功 ROM 完全一致）；RM profile 键（`EnableGpuFirmware=0`、`RmDisableGspLoad=1` 等）均已写入。
- **30HX QDC 显示目标**（`QueryDisplayConfig`）：
  - `0x7100` `HDMI` conn=0 avail=False active=False edidValid=False
  - `0x7101` `HDMI` conn=1 avail=False active=False edidValid=False
  - **`0x7102` `DP_EXT` conn=0 avail=False active=False edidValid=False**
  - **`0x7103` `DP_EXT` conn=1 avail=False active=False edidValid=False**
  - `0x7400`–`0x7403` `DVI`（未连接占位目标）
- **EFI 日志关键行**（最近一次含显示 EFI 交接的开机 `2026-12-30 21:21:42`）：
  - `FUSE_SHADOWS restored=8 en=1 g3=0 g23=0 bg3=0 ... wdata=0`
  - `FUSE_DISPLAY ran=true ... post_pmc=40000101 ...`
  - `FUSE_DISPLAY_FUSES ... dis=00000001/00000000`（写前=1，写后=0，显示禁用影子已清零）
  - `FUSE_DISPLAY_V2 READY devid=2189 sms=24 swap=false`
  - `CMPUNLOCKER: HANDOFF_READY Full`

### 测试者补充信息
- **显卡**：ASUS CMP 30HX（子系统 `1043:8805`，VBIOS `90.16.58.00.21`），1536 CUDA 核心已解锁。
- **物理接口状态**：**DP 接口（J1）尚未焊接**，接口周边 HPD/AUX 外围阻容是否齐全尚待核对 PCB。
- **启动持久化状态**：当前自动重挂 `BootNext` 的计划任务 `CMP30HX-DisplayBootNext` 处于 **Disabled** 状态（所以后续重启不会自动再跑显示 EFI，而 Gen3 任务正常启用）。本次结果中的 VBIOS 覆盖来自注册表 `0004`（在 Windows 驱动启动时加载），但显示引擎的 EFI 阶段状态在本轮系统运行期内来自上次 21:21 的开机交接。
- **稳定性历史**：测试期间出现过 `nvlddmkm` TDR（含 FurMark OpenGL 超频负载期间），TDR 会使 PCIe 链路回到 Gen1，由 TDR 恢复任务拉回 Gen3 x16。

### 初步分析
在 VBIOS 覆盖、驱动 CPU-RM profile 与上一轮 EFI 显示交接都已到位的情况下，`DP_EXT` 逻辑目标已被 Windows 枚举，但 NVAPI 只给出低位掩码 `0xf`。尚不能区分是驱动版本（621.47 vs 621.72）还是 DP 物理接口/外围电路未焊接所致，欢迎有已焊接 DP 座子的朋友补充对照数据。
