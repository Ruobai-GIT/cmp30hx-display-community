# Rommel CMP 30HX Unlocker v1.1 → NOFLR 显示解锁桥接

把第三方 **CMP 30HX Unlocker v1.1**（作者 [rommel193911](https://github.com/rommel193911-sudo/cmp30hx-unlocker)）与
本仓库的 **NOFLR CMP 30HX 显示解锁 EFI** 串成一条启动链：

```text
BootNext / BootOrder
  └─ \EFI\CMP30HX\CMP30HX.EFI      Rommel v1.1（PCIe Gen3 / 视频引擎 / ReBAR / TPC 等易失解锁）
       └─ tx.ini: chain_target = \EFI\30HX\BOOTX64.EFI
            └─ \EFI\30HX\BOOTX64.EFI   本仓库 NOFLR 显示解锁 EFI
                 └─ Windows Boot Manager（bootmgfw.efi）
```

> **致谢**：感谢 **rommel193911** 制作并发布 CMP 30HX Unlocker v1.1；也感谢其 README 中致谢的
> [nv-uefi-unlocker](https://github.com/nv-uefi-unlocker)、[Cyridd/cmpunlocker](https://github.com/Cyridd/cmpunlocker)、
> [dartraiden/NVIDIA-patcher](https://github.com/dartraiden/NVIDIA-patcher) 与 TechPowerUp（GPU-Z）。
> 本仓库显示解锁部分还基于 [wen111222333/cmp30hx-display-unlock](https://github.com/wen111222333/cmp30hx-display-unlock)、
> [cat3399/cmp40hx-display-unlock](https://github.com/cat3399/cmp40hx-display-unlock)、
> [physicsdolphin/nv-uefi-unlocker](https://github.com/physicsdolphin/nv-uefi-unlocker) 与
> [pw066750-dotcom/cmp30hx-tu116-unlock](https://github.com/pw066750-dotcom/cmp30hx-tu116-unlock) 等工作，详见
> [`../../THIRD_PARTY_NOTICES.md`](../../THIRD_PARTY_NOTICES.md)。

## 重要说明（不包含/不分发 Rommel 二进制）

- Rommel 仓库目前只有 `README.md`、`SHA256SUMS.txt` 和 GitHub Release 中的单个
  `CMP30HXUnlocker-v1.1.exe`，没有源代码，也没有声明开源许可证。
- 本目录**不包含任何 Rommel 二进制或提取物**，只包含安装/回滚脚本和文档。
- 安装脚本在运行时：
  1. 校验官方 `CMP30HXUnlocker-v1.1.exe` 的 SHA-256：
     `05ce48fceea1598ab70f6c10906c23b77ce4adccd34b6ca9972e7ff14b9431e0`；
  2. 从该 exe 内嵌 ZIP 中提取 `payload/*` 的 8 个文件并逐一校验大小与 SHA-256；
  3. 只部署其中的 7 个根目录 `.bin` 和 EFI 到 ESP，不部署 `assets/bgm.mp3`、`tools/GPU-Z.exe`。
- 如果本机没有该 exe，真实安装模式会从官方 Release 下载到
  `C:\ProgramData\cmp-display\rommel-bridge\CMP30HXUnlocker-v1.1.exe` 后再校验；
  `-PlanOnly` 只做只读预览，不会下载或写盘。

## 图形版入口

从 [Releases](https://github.com/Ruobai-GIT/cmp30hx-display-community/releases) 下载 v1.1.0 组合图形版，保留“同时安装 Rommel v1.1”并点 **开始安装**。安装器会先安装显示方案，再调用本目录的桥接脚本，无需手动重复安装。**组合启动链为实验性，尚未实机重启验证。** 首次保留一次性启动，勿勾选持久化。一次性只指启动选择，不代表自动回滚文件、配置或任务。

## 手动运行桥接脚本的前提条件

1. **已安装本仓库的显示解锁**：ESP 上存在 `\EFI\30HX\BOOTX64.EFI`，并且 Windows 注册表里
   已有 CMP 30HX 的显示 profile（`vbios` 327168 字节 + `EnableGpuFirmware=0` +
   `RmDisableGspLoad=1`）。通常先运行 `CMP30HX-Setup.exe`、`OneClick-Install.cmd` 或
   `scripts\install_display.ps1`。
2. 管理员权限的 Windows PowerShell（`-PlanOnly` 除外）。
3. 官方 `CMP30HXUnlocker-v1.1.exe`（可放在任意路径并用 `-UnlockerExe` 指定）。
4. 有核显/亮机卡或可靠的 BIOS 恢复手段；首次请先使用一次性 `BootNext` 测试。

## 快速使用

### 1. 只读预览（强烈建议先跑）

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\rommel-display\Install-RommelDisplayBridge.ps1 `
    -PlanOnly -UnlockerExe D:\CMP30HXUnlocker-v1.1.exe -EspDrive R:
```

`-PlanOnly` 不会写 ESP、注册表、计划任务或 NVRAM；它会打印将写入的 `tx.ini`、冲突标记清理、
`tu116-*.txt` 处理、计划任务状态和启动项预览。

### 2. 一次性测试（推荐首次）

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\rommel-display\Install-RommelDisplayBridge.ps1 `
    -UnlockerExe D:\CMP30HXUnlocker-v1.1.exe -EspDrive R:
```

- 默认只设置 **一次性 `BootNext`** 指向 `\EFI\CMP30HX\CMP30HX.EFI`，**不修改 `BootOrder`**；
  这次重启会走 `Rommel → 显示 EFI → Windows`，下次重启恢复原启动顺序。
- 如果原系统启用了显示安装器的 `CMP30HX-DisplayBootNext` 开机任务，它会在下次进入 Windows
  时把 `BootNext` 重新指向仅显示 EFI（这是“一次性测试”的预期行为；如需每天走完整链，用下一步）。

### 3. 日常持久链（确认一次性测试正常后再用）

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\rommel-display\Install-RommelDisplayBridge.ps1 `
    -UnlockerExe D:\CMP30HXUnlocker-v1.1.exe -EspDrive R: -PersistInBootOrder
```

- 把桥接启动项放到 `BootOrder` 首位，并禁用显示安装器的 `CMP30HX-DisplayBootNext`
  任务（否则该任务会在每次进入 Windows 后重挂仅显示 EFI 的 `BootNext`，跳过 Rommel）。
- 如果桥接失败，固件应回落到 `BootOrder` 中的下一个启动项（通常是 Windows Boot Manager）；
  也可在开机菜单手动选 Windows Boot Manager，或运行回滚脚本。

### 4. 重启后自检

```powershell
python community\collect_display_report.py
```

确认 `Display Active: Enabled`、输出掩码、驱动状态等；如桥接 EFI 需要诊断日志，安装时加
`-EnableRommelLog`（`tx.ini` 改为 `output = normal`、`no_log = false`、`no_console = false`）。

## 默认行为与开关

默认写入的 `tx.ini`：

```ini
# CMP 30HX Unlocker v1.1 - Rommel -> NOFLR display bridge
output = ultrafast
no_log = true
no_console = true
i_know_what_i_am_doing = 0
reconnect = off
chain_target = \EFI\30HX\BOOTX64.EFI
```

| 参数 | 作用 |
|---|---|
| `-UnlockerExe <path>` | 指定官方 `CMP30HXUnlocker-v1.1.exe`；省略时搜索常见路径，真实安装模式找不到会下载官方 v1.1.0 Release |
| `-RommelEfi <path>` | 指定自定义/已签名 Rommel EFI；其规范化 PE 哈希必须等于 `adbca749252af1a885f736bf29158c32611d97f5a8269ad324573089ba12fb7f`，否则需 `-AllowCustomEfi` |
| `-EspDrive <R:>` | 指定 ESP 盘符；省略时自动查找 GPT ESP 分区（必要时临时挂载盘符） |
| `-InstallDir <dir>` | 备份/工作目录，默认 `C:\ProgramData\cmp-display` |
| `-EnableMediaUnlock` | 写入 `\tu116-media.txt`（默认关闭；显示 EFI 自己会清 NVDEC/NVENC 影子） |
| `-EnableRebar` | 写入 `\tu116-rebar.txt`（8 GiB ReBAR；默认关闭） |
| `-EnableTpcUnlock` | 写入 `\tu116-tpc-unlock.txt`（动态 24 SM；默认关闭；显示 EFI 已解锁健康 TPC） |
| `-EnableGen3InEfi` | 写入 `\tu116-gen3.txt`（Rommel 在 EFI 内做 Gen3；**默认关闭**，其 Gen3 后 FLR 路径可能与 NOFLR 显示设计冲突；Gen3 请继续用 Windows 任务 `CMP30HX-Gen3Speed`） |
| `-PreserveFeatureMarkers` | 不管理四个 `tu116-*.txt`，原样保留（默认会备份后删除未由 `-Enable*` 选中的标记） |
| `-EnableRommelLog` | 使用诊断型 `tx.ini`（`output = normal`、`no_log = false`、`no_console = false`） |
| `-PersistInBootOrder` | 桥接启动项放 `BootOrder` 首位，并禁用 `CMP30HX-DisplayBootNext` 任务 |
| `-NoArm` | 只部署文件，不创建/修改任何 UEFI 启动项 |
| `-PlanOnly` | 只读预览，不写 ESP/注册表/任务/NVRAM |
| `-AllowUnverifiedHash` | 允许非官方 SHA-256 的 unlocker exe（仅明确知情时使用） |
| `-AllowCustomEfi` | 允许规范化 PE 哈希不匹配的 `-RommelEfi`（仅明确知情时使用） |

### 关于 `tu116-*.txt` 默认关闭的说明

- 显示 EFI 自身会清理 `FUSE_OPT_NVDEC_DISABLE` / `FUSE_OPT_NVENC_DISABLE` 等显示/视频影子并
  解锁健康 TPC（参考卡 24 SM），因此默认不启用 Rommel 的 `tu116-media.txt`、`tu116-tpc-unlock.txt`。
- Rommel 的 `tu116-gen3.txt` 路径可能触发 Gen3 后 FLR，与本仓库 NOFLR 显示交接冲突；
  默认关闭，Gen3 继续由 Windows 开机任务 `CMP30HX-Gen3Speed` 完成。
- 如你明确要 Rommel 的 ReBAR/媒体/TPC/Gen3 实验功能，可传对应 `-Enable*` 开关，或用
  `-PreserveFeatureMarkers` 保留现有标记（风险自负；建议先一次性测试）。

## Secure Boot 与签名 EFI

- 脚本会检查 Secure Boot 状态（`Confirm-SecureBootUEFI`）。
- Secure Boot 关闭时，默认部署官方未签名 `payload/BOOTX64.EFI`。
- Secure Boot 开启时，必须提供本地已签名且规范化 PE 哈希匹配的 `BOOTX64.EFI`：
  - 脚本会优先查找 `C:\ProgramData\CMP30HXUnlocker\payload\BOOTX64.EFI`；
  - 也可用 `-RommelEfi <signed BOOTX64.EFI>` 指定（可用 Rommel GUI 的“安全启动自签名助手”生成）。
- 规范化 PE 哈希计算（忽略 PE 校验和、证书表及签名尾部）：

```powershell
python .\tools\rommel-display\rommel_bridge.py pe-hash --file <path>\BOOTX64.EFI
```

官方 payload 的规范化 PE 哈希为
`adbca749252af1a885f736bf29158c32611d97f5a8269ad324573089ba12fb7f`；本地签名副本和官方
未签名副本应得到同一规范化哈希。

## 安装器做了什么

1. 校验官方 exe 和 8 个 `payload/*` 文件；临时解压到 `%TEMP%`，安装完删除。
2. 检查显示 EFI、GPU 注册表 profile 和 Secure Boot。
3. 备份将被覆盖/删除的文件到
   `C:\ProgramData\cmp-display\rommel-bridge-backup-<timestamp>\`（保留相对路径），并写入
   `install-manifest.json`、`boot-status-before.json`、`task-states-before.json`。
4. 复制 7 个根目录 payload `.bin` 到 ESP 根目录；复制选定 Rommel EFI 到
   `\EFI\CMP30HX\CMP30HX.EFI`。
5. 写入 `tx.ini`；删除冲突标记（`chain-target.txt`、`chain-target-disk.txt`、`tx-*.txt`、
   `i_know_what_i_am_doing.txt` 等，先备份）；按开关写入/清理 `tu116-*.txt`。
6. 禁用冲突任务 `CMP30HX-PCIe-Speed`；`-PersistInBootOrder` 时同时禁用
   `CMP30HX-DisplayBootNext`。`CMP30HX-Gen3Speed` 保持不动。
7. 默认设置一次性 `BootNext`（`CMP30HX Rommel Display Chain`）；`-PersistInBootOrder`
   则放入 `BootOrder` 首位并设置 `BootNext`；`-NoArm` 跳过。

**不会做**：刷写 SPI/BIOS、写 OTP 熔丝、修改 `bootmgfw.efi`、BCD、`\EFI\Boot\bootx64.efi`、
删除/覆盖显示 EFI `\EFI\30HX\BOOTX64.EFI` 或 GPU 注册表 profile。

## 回滚

先预览：

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\rommel-display\Uninstall-RommelDisplayBridge.ps1 `
    -PlanOnly -EspDrive R:
```

确认后执行：

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\rommel-display\Uninstall-RommelDisplayBridge.ps1 -EspDrive R:
```

回滚脚本会：

- 通过 `rommel_bridge.py boot remove` 从 `BootOrder` 移除桥接槽并清除指向它的 `BootNext`；
- 按最新备份的 `install-manifest.json` 恢复被覆盖的文件，删除安装器新建的文件，重新启用被禁用的计划任务；
- 保留显示 EFI 和 GPU 注册表 profile；如需连显示解锁一起卸载，再运行 `scripts\uninstall_display.ps1`。

无备份时可用 `-BackupDir <目录>` 指定备份；`-KeepRootPayload` 可保留 ESP 根目录的 Rommel `.bin`；
`-NoBootEntry` 跳过 NVRAM 操作。

## 辅助命令

```powershell
# 查看桥接脚本子命令
python .\tools\rommel-display\rommel_bridge.py --help

# 只读查看当前 UEFI BootOrder/BootNext/槽位
python .\tools\rommel-display\rommel_bridge.py boot status

# 校验并提取官方 exe 的 payload 到指定目录
python .\tools\rommel-display\rommel_bridge.py extract --exe D:\CMP30HXUnlocker-v1.1.exe --out .\tmp-payload
```

## 验证范围与限制

- 已通过：PowerShell 语法解析、`py_compile`、官方 exe 与 8 个 payload 哈希校验、
  `pe-hash`（本地签名副本与官方 payload 规范化哈希一致）、`-PlanOnly` 对真实 ESP `R:` 的只读预览、
  临时目录模拟 ESP 的安装/回滚测试。
- **尚未在本机真实重启验证** `Rommel → 显示 EFI → Windows` 桥接链；请先按上文用一次性
  `BootNext` 测试，确认正常后再考虑 `-PersistInBootOrder`。
- 仅在一张 ASUS CMP 30HX（TU116-100，VBIOS `90.16.58.00.21`）的既有显示解锁环境上做静态/模拟验证；
  其他板型、VBIOS、驱动或 Secure Boot 组合需自行验证。

## 故障恢复

- 一次性模式：桥接 EFI 失败时固件会按原 `BootOrder` 回落；也可运行
  `python .\scripts\uefi_boot_helper.py --cancel-next` 清除 `BootNext`。
- 持久模式：开机按 BIOS 启动菜单选择 Windows Boot Manager，进入 Windows 后运行上面的回滚脚本。
- 显示 EFI 本身异常时：参考 [`../../README.md`](../../README.md) 与
  [`../../community/KNOWN-ISSUES.md`](../../community/KNOWN-ISSUES.md)。
