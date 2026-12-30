---
name: 30HX 显示解锁测试反馈
about: 提交不同板卡/主板/系统/驱动环境下的测试结果（成功或失败都欢迎）
title: "[Test] 品牌型号 - 主板 - 系统 - 驱动版本"
labels: test-report
assignees: ""
---

### 1. 基本信息（必填）
- 显卡品牌 / PCB 版本 / 子系统 ID（如 `1043:8805`）：
- 主板型号 / BIOS 版本：
- Windows 版本与内部版本号（如 Win11 23H2 22631）：
- NVIDIA 驱动版本与 `nvidia-smi` KMD 版本（如 `621.47 / 32.0.16.2147`）：
- 原厂 VBIOS 版本（如 `90.16.58.00.21`）：

### 2. 物理接口状态（必填！）
- DP / HDMI / DVI 接口是否已焊接：□ 已焊接　□ 未焊接
- 接口周边 HPD 上拉电阻、AUX 电容、ESD 芯片是否齐全（不确定请拍照）：
- 接口正反面清晰照片（可拖入本框，请遮住标签序列号）：

### 3. 显示器与测试连接方式
- 显示器型号与分辨率/刷新率：
- 显示器接在哪个口（30HX 哪个口 / 核显 / 亮机卡）：
- 是否有可正常亮机的备用显卡或核显：□ 有　□ 无

### 4. 实测结果
- 设备管理器是否有 Code 43：□ 否　□ 是
- `nvidia-smi`：`Display Attached=`　`Display Active=`
- 是否实际点亮画面（分辨率/刷新率）：
- 是否出现蓝屏或 TDR 驱动重置（`nvlddmkm` Event 14/153）：

### 5. 只读采集脚本输出
运行 `python community/collect_display_report.py` 后，把生成的 `summary-for-issue.md` 内容粘贴在下方，并可附上脱敏后的 `cmp30hx-report-*.zip`：

```
（粘贴在这里）
```
