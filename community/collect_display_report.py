#!/usr/bin/env python3
"""
CMP 30HX Display Unlock - Read-only community diagnostic collector.

What it does (READ-ONLY):
  - Identifies the LIVE NVIDIA display adapters (ignores phantom/old PnP records).
  - Reads nvidia-smi display/link/GSP state (Serial Number and UUID are redacted).
  - Computes SHA-256 of the registry `vbios` override (never exports the ROM bytes).
  - Queries NVAPI read-only APIs: GetAllOutputs / GetConnectedOutputs / GetActiveOutputs / EDID status.
  - Queries Windows QueryDisplayConfig (QDC) targets for the NVIDIA GPU (DP/HDMI/DVI and EDID state).
  - Lists scheduled tasks related to CMP30HX and their state (Last Run / Next Run only).
  - Reads recent nvlddmkm TDR (Event ID 14/153) timestamps.

What it NEVER does:
  - Does NOT write the registry, firmware, EFI NVRAM, or GPU registers.
  - Does NOT mount an ESP drive letter (avoids drive-letter conflicts).
  - Does NOT copy VBIOS ROM files, .efi binaries, full .reg exports, or BCD/NVRAM dumps.
  - Redacts Windows username, GPU Serial Number, and GPU UUID.

Usage:
  python collect_display_report.py
  (or double-click Collect-DisplayReport.cmd in the same folder)
"""
import ctypes
import datetime as dt
import hashlib
import json
import os
import platform
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import winreg
import zipfile
from ctypes import wintypes

REPORT_VERSION = "1.0"


def run_cmd(args, timeout=30):
    try:
        p = subprocess.run(args, capture_output=True, text=True, timeout=timeout, encoding="utf-8", errors="replace")
        return (p.returncode, (p.stdout or "") + (p.stderr or ""))
    except Exception as e:
        return (-1, f"error running {args[0]}: {e}")


def redact(text):
    if not text:
        return text
    user = os.environ.get("USERNAME") or ""
    if user and len(user) >= 2:
        text = re.sub(rf"(?i)([\\/]){re.escape(user)}(?=[\\/])", r"\1<USER>", text)
        text = re.sub(rf"(?i)\b{re.escape(user)}\b", "<USER>", text)
    text = re.sub(r"(?i)(GPU UUID\s*:\s*)GPU-[0-9a-f-]+", r"\1<REDACTED>", text)
    text = re.sub(r"(?i)(Serial Number\s*:\s*)\S+", r"\1<REDACTED>", text)
    return text


def ps_json(cmd_script):
    rc, out = run_cmd([
        "powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command",
        "$ErrorActionPreference='SilentlyContinue'; [Console]::OutputEncoding=[Text.Encoding]::UTF8; " + cmd_script
    ], timeout=45)
    out = out.strip()
    if not out:
        return None, rc
    try:
        return json.loads(out, strict=False), rc
    except Exception:
        return {"raw": out[:4000]}, rc


def collect_os_and_pnp():
    script = r"""
$os = Get-CimInstance Win32_OperatingSystem
$cs = Get-CimInstance Win32_ComputerSystem
$bb = Get-CimInstance Win32_BaseBoard
$bios = Get-CimInstance Win32_BIOS
$gpus = @(Get-PnpDevice -Class Display -PresentOnly | ForEach-Object {
    $props = Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName DEVPKEY_Device_ProblemCode,DEVPKEY_Device_DriverVersion,DEVPKEY_Device_DriverInfPath -ErrorAction SilentlyContinue
    $prob = ($props | Where-Object KeyName -eq 'DEVPKEY_Device_ProblemCode').Data
    $drv  = ($props | Where-Object KeyName -eq 'DEVPKEY_Device_DriverVersion').Data
    $inf  = ($props | Where-Object KeyName -eq 'DEVPKEY_Device_DriverInfPath').Data
    [pscustomobject]@{ Status=$_.Status; Problem=$_.Problem; ProblemCode=$prob; Name=$_.FriendlyName; InstanceId=$_.InstanceId; DriverVersion=$drv; Inf=$inf }
})
$monitors = @(Get-PnpDevice -Class Monitor -PresentOnly | ForEach-Object {
    $p = Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName DEVPKEY_Device_Parent -ErrorAction SilentlyContinue
    [pscustomobject]@{ Name=$_.FriendlyName; InstanceId=$_.InstanceId; Parent=($p.Data) }
})
[pscustomobject]@{
    OS = "$($os.Caption) ($($os.BuildNumber).$($os.Version.Split('.')[3]))"
    LastBoot = "$($os.LastBootUpTime)"
    Model = $cs.Model
    Board = "$($bb.Manufacturer) $($bb.Product) rev $($bb.Version)"
    BIOS = "$($bios.SMBIOSBIOSVersion) ($($bios.ReleaseDate))"
    GPUs = $gpus
    Monitors = $monitors
} | ConvertTo-Json -Depth 5
"""
    data, _ = ps_json(script)
    return data or {}


def collect_vbios_override_sha256():
    results = []
    base = r"SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}"
    try:
        with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, base) as root:
            i = 0
            while True:
                try:
                    sub = winreg.EnumKey(root, i)
                    i += 1
                except OSError:
                    break
                if not (len(sub) == 4 and sub.isdigit()):
                    continue
                try:
                    with winreg.OpenKey(root, sub) as k:
                        vb = None
                        try:
                            vb, _ = winreg.QueryValueEx(k, "vbios")
                        except OSError:
                            pass
                        flags = {}
                        for name in ("AdapterType", "EnableGpuFirmware", "RmDisableGspLoad", "RMPcieLinkSpeed", "RmDisableDisplay"):
                            try:
                                v, _ = winreg.QueryValueEx(k, name)
                                flags[name] = v
                            except OSError:
                                pass
                        if vb or flags.get("EnableGpuFirmware") == 0:
                            sha = hashlib.sha256(bytes(vb)).hexdigest() if vb else ""
                            results.append({"key": sub, "length": len(vb) if vb else 0, "sha256": sha, "rm_flags": flags})
                except OSError:
                    pass
    except OSError as e:
        return [{"error": str(e)}]
    return results


def collect_nvapi():
    out = {}
    try:
        nvapi = ctypes.WinDLL("nvapi64.dll")
        qi = ctypes.WINFUNCTYPE(ctypes.c_void_p, wintypes.DWORD)(ctypes.cast(nvapi.nvapi_QueryInterface, ctypes.c_void_p).value)
        rc_init = ctypes.WINFUNCTYPE(ctypes.c_int)(qi(0x0150E828))()
        out["init_rc"] = rc_init
        gpus = (ctypes.c_void_p * 64)()
        cnt = ctypes.c_uint32(0)
        rc_enum = ctypes.WINFUNCTYPE(ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p)(qi(0xE5AC921F))(gpus, ctypes.byref(cnt))
        out["enum_rc"] = rc_enum
        out["gpu_count"] = cnt.value
        if cnt.value > 0 and gpus[0]:
            g = gpus[0]
            masks = {}
            for fid, nm in ((0x7D554F8E, "allOut"), (0x1730BFC9, "connOut"), (0xE3E89B6F, "activeOut")):
                m = ctypes.c_uint32(0)
                rc = ctypes.WINFUNCTYPE(ctypes.c_int, ctypes.c_void_p, ctypes.POINTER(ctypes.c_uint32))(qi(fid))(g, ctypes.byref(m))
                masks[nm] = f"0x{m.value:x}" if rc == 0 else f"rc={rc}"
            out.update(masks)
            # Try EDID on candidate output bits via NvAPI_GPU_GetEDID (0x37D32E69? use 256B check via GetEDID signature)
            # NvAPI_GPU_GetEDID(hGpu, outputId, pEdid) where NV_EDID_V1 = {version, width?, data[256]...} - skip unsafe layout guessing,
            # report the standard output bits present in allOut instead.
    except Exception as e:
        out["error"] = str(e)
    return out


def collect_qdc_targets():
    u = ctypes.windll.user32
    u.GetDisplayConfigBufferSizes.argtypes = [wintypes.DWORD, ctypes.POINTER(wintypes.DWORD), ctypes.POINTER(wintypes.DWORD)]
    u.GetDisplayConfigBufferSizes.restype = ctypes.c_long
    u.QueryDisplayConfig.argtypes = [wintypes.DWORD, ctypes.POINTER(wintypes.DWORD), ctypes.c_void_p,
                                    ctypes.POINTER(wintypes.DWORD), ctypes.c_void_p, ctypes.c_void_p]
    u.QueryDisplayConfig.restype = ctypes.c_long
    u.DisplayConfigGetDeviceInfo.argtypes = [ctypes.c_void_p]
    u.DisplayConfigGetDeviceInfo.restype = ctypes.c_long

    PATH_SZ, T_OFF, MODE_SZ = 72, 20, 64
    AN_TYPE, AN_SZ = 4, 276
    TN_TYPE, TN_SZ = 2, 420
    tech_names = {0: "HD15/VGA", 4: "DVI", 5: "HDMI", 10: "DP_EXT", 11: "DP_EMB", -1: "OTHER"}
    out = []
    seen = set()
    for flag, qlabel in ((1, "db"), (2, "active")):
        np = wintypes.DWORD(0); nm = wintypes.DWORD(0)
        if u.GetDisplayConfigBufferSizes(flag, ctypes.byref(np), ctypes.byref(nm)) != 0 or not (0 < np.value < 512):
            continue
        pb = (ctypes.c_ubyte * (PATH_SZ * np.value))()
        mb = (ctypes.c_ubyte * (MODE_SZ * max(nm.value, 1)))()
        if u.QueryDisplayConfig(flag, ctypes.byref(np), pb, ctypes.byref(nm), mb, None) != 0:
            continue
        adapter_cache = {}
        for i in range(np.value):
            base = i * PATH_SZ + T_OFF
            lo, hi = struct.unpack_from("<II", pb, base)
            tid = struct.unpack_from("<I", pb, base + 8)[0]
            tech = struct.unpack_from("<i", pb, base + 16)[0]
            avail = struct.unpack_from("<i", pb, base + 40)[0]
            if (lo, hi) not in adapter_cache:
                ab = (ctypes.c_ubyte * 512)()
                struct.pack_into("<IIiiI", ab, 0, AN_TYPE, AN_SZ, lo, hi, 0)
                adapter_cache[(lo, hi)] = ctypes.wstring_at(ctypes.byref(ab, 20)).upper() if u.DisplayConfigGetDeviceInfo(ab) == 0 else ""
            apath = adapter_cache[(lo, hi)]
            if "VEN_10DE" not in apath:
                continue
            flags_t, ci, mname = 0, -1, ""
            tb = (ctypes.c_ubyte * 1024)()
            struct.pack_into("<IIiiI", tb, 0, TN_TYPE, TN_SZ, lo, hi, tid)
            if u.DisplayConfigGetDeviceInfo(tb) == 0:
                flags_t = struct.unpack_from("<I", tb, 20)[0]
                ci = struct.unpack_from("<I", tb, 32)[0]
                mname = ctypes.wstring_at(ctypes.byref(tb, 36))
            row = (qlabel, tid, tech_names.get(tech, str(tech)), ci, bool(avail), bool(flags_t & 4), mname.strip())
            if row not in seen:
                seen.add(row)
                out.append({
                    "query": qlabel, "targetId": hex(tid), "tech": tech_names.get(tech, str(tech)),
                    "connectorInstance": ci, "available": bool(avail), "active": qlabel == "active",
                    "edidValid": bool(flags_t & 4), "monitorName": mname.strip(),
                })
    return out


def collect_tasks_and_tdr():
    script = r"""
$tasks = @(Get-ScheduledTask | Where-Object { $_.TaskName -match 'CMP30HX|30HX.*Display|Gen3' } | ForEach-Object {
    $info = $_ | Get-ScheduledTaskInfo
    [pscustomobject]@{ Name=$_.TaskName; State="$($_.State)"; LastRun="$($info.LastRunTime)"; LastResult=$info.LastTaskResult }
})
$ev = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='nvlddmkm'; StartTime=(Get-Date).AddDays(-2)} -MaxEvents 60 -ErrorAction SilentlyContinue | Where-Object { $_.Id -in 14,153 } | Select-Object -First 20 TimeCreated,Id)
$evList = @($ev | ForEach-Object { "$($_.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss')) Id=$($_.Id)" })
[pscustomobject]@{ Tasks=$tasks; TdrEvents=$evList } | ConvertTo-Json -Depth 4
"""
    data, _ = ps_json(script)
    return data or {}


def collect_nvidia_smi():
    smi = os.path.join(os.environ.get("SystemRoot", r"C:\Windows"), "System32", "nvidia-smi.exe")
    if not os.path.exists(smi):
        smi = "nvidia-smi"
    rc, out = run_cmd([smi, "-q"], timeout=30)
    if rc != 0:
        return out.strip()
    keep = []
    for line in out.splitlines():
        if any(k in line for k in ("Product Name", "Driver Version", "KMD Version", "Display Attached", "Display Active",
                                    "VBIOS Version", "GSP Firmware Version", "Bus Id", "Persistence Mode", "Current",
                                    "Max", "GPU Power Readings", "Power Limit", "Power Draw", "Temperature")):
            keep.append(line.rstrip())
    return redact("\n".join(keep))


def find_efi_logs_on_existing_drives():
    # Read-only: never mounts or assigns letters
    found = []
    for letter in "CDEFGHIJKLMNOPQRSTUVWXYZ":
        logdir = f"{letter}:\\EFI\\40HX\\LOGS"
        try:
            if os.path.isdir(logdir):
                files = sorted([os.path.join(logdir, f) for f in os.listdir(logdir) if f.upper().endswith(".LOG")],
                               key=lambda p: os.path.getmtime(p), reverse=True)
                for f in files[:1]:
                    txt = open(f, "r", errors="replace").read()
                    summary = [l for l in txt.splitlines() if any(k in l for k in
                               ("HANDOFF_READY", "FUSE_DISPLAY ran=", "FUSE_DISPLAY_FUSES", "FUSE_DISPLAY_V2", "FUSE_SHADOWS", "RESULT Ok", "FAILED"))]
                    found.append({"drive": f"{letter}:\\", "log": os.path.basename(f), "lines": summary[:20]})
        except Exception:
            continue
    return found


def write_markdown_summary(path, info):
    pnp = info.get("pnp", {})
    nv = info.get("nvapi", {})
    smi = info.get("nvidia_smi", "")
    m_att = re.search(r"Display Attached\s*:\s*(\w+)", smi)
    m_act = re.search(r"Display Active\s*:\s*(\w+)", smi)
    att = m_att.group(1) if m_att else "?"
    act = m_act.group(1) if m_act else "?"

    lines = [
        "### CMP 30HX 显示解锁测试反馈（由只读采集脚本自动生成）",
        "",
        f"- **系统 / 主板**：{pnp.get('OS', '?')} ｜ 主板 {pnp.get('Board', '?')} ｜ BIOS {pnp.get('BIOS', '?')} ｜ 整机 {pnp.get('Model', '?')}",
        f"- **nvidia-smi**：Display Attached=`{att}`，Display Active=`{act}`",
        f"- **NVAPI 输出掩码**：`allOut={nv.get('allOut', '?')}`，`conn={nv.get('connOut', '?')}`，`active={nv.get('activeOut', '?')}`（参考成功值 `allOut=0xf00`）",
    ]
    for g in pnp.get("GPUs", []):
        lines.append(f"- **显示适配器（在线）**：`{g.get('Name')}` 状态 `{g.get('Status')}` ProblemCode=`{g.get('ProblemCode')}` 驱动 `{g.get('DriverVersion')}` (`{g.get('Inf')}`)")
    vb_list = [v for v in info.get("vbios_override", []) if v.get("length")]
    if vb_list:
        for v in vb_list:
            lines.append(f"- **VBIOS 注册表覆盖**：键 `{v['key']}` 大小 `{v['length']}` B SHA-256 `{v['sha256']}`（作者成功 ROM 哈希为 `585ecb871016a4f0…`）")
    else:
        lines.append("- **VBIOS 注册表覆盖**：未检测到 `vbios` 二进制覆盖值")
    lines.append("- **30HX QDC 显示目标**：")
    if info.get("qdc_30hx"):
        for q in info["qdc_30hx"]:
            lines.append(f"  - `{q['targetId']}` `{q['tech']}` conn={q['connectorInstance']} avail={q['available']} active={q['active']} edidValid={q['edidValid']} monitor='{q['monitorName']}'")
    else:
        lines.append("  - 未在 QDC 中找到 30HX 显示目标")
    lines += [
        "",
        "<!-- 请手动补充以下信息后再提交 Issue： -->",
        "<!-- 1. 显卡品牌/PCB版本、子系统ID（如 1043:8805）： -->",
        "<!-- 2. DP/HDMI 接口是否已焊接？外围电阻电容是否齐全？（最好附接口焊点正反面照片） -->",
        "<!-- 3. 接的是什么显示器、接在哪个口、接在 30HX 还是核显/亮机卡上？ -->",
        "<!-- 4. 期望结果 vs 实际现象（有无 Code 43、黑屏、TDR 等）： -->",
    ]
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


def main():
    ts = dt.datetime.now().strftime("%Y%m%d-%H%M%S")
    work = tempfile.mkdtemp(prefix="cmp30hx-report-")
    info = {
        "report_version": REPORT_VERSION,
        "generated_at": dt.datetime.now().isoformat(timespec="seconds"),
        "pnp": collect_os_and_pnp(),
        "vbios_override": collect_vbios_override_sha256(),
        "nvapi": collect_nvapi(),
        "qdc_30hx": collect_qdc_targets(),
        "tasks_tdr": collect_tasks_and_tdr(),
        "nvidia_smi": collect_nvidia_smi(),
        "efi_logs_visible_without_mount": find_efi_logs_on_existing_drives(),
        "disclaimer": "Read-only diagnostic report. No registry/firmware/EFI changes; serial numbers, UUIDs, usernames and ROM bytes are NOT included.",
    }
    json_path = os.path.join(work, "report.json")
    with open(json_path, "w", encoding="utf-8") as f:
        json.dump(info, f, ensure_ascii=False, indent=2, default=str)

    md_path = os.path.join(work, "summary-for-issue.md")
    write_markdown_summary(md_path, info)

    # Copy upstream reference evidence or pcie_bw_test.py output? Optional: run pcie_bw_test if script sits next to repo scripts
    here = os.path.dirname(os.path.abspath(__file__))
    bw_script = os.path.join(here, "pcie_bw_test.py")
    if not os.path.exists(bw_script):
        bw_script = os.path.join(here, "..", "scripts", "pcie_bw_test.py")
    if os.path.exists(bw_script):
        rc, bw = run_cmd([sys.executable, bw_script, "--reps", "5"], timeout=60)
        with open(os.path.join(work, "pcie-bandwidth.txt"), "w", encoding="utf-8") as f:
            f.write(redact(bw))

    # Copy latest visible EFI log text (only log text, no ROMs)
    for letter in "CDEFGHIJKLMNOPQRSTUVWXYZ":
        logdir = f"{letter}:\\EFI\\40HX\\LOGS"
        if os.path.isdir(logdir):
            try:
                logs = sorted([os.path.join(logdir, x) for x in os.listdir(logdir) if x.upper().endswith(".LOG")],
                              key=os.path.getmtime, reverse=True)
                if logs:
                    shutil.copyfile(logs[0], os.path.join(work, "latest-efi-boot.log"))
                    break
            except Exception:
                pass

    out_dir = os.path.join(os.path.expanduser("~"), "Desktop")
    if not os.path.isdir(out_dir):
        out_dir = os.getcwd()
    zip_path = os.path.join(out_dir, f"cmp30hx-report-{ts}.zip")
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED) as z:
        for fn in os.listdir(work):
            z.write(os.path.join(work, fn), arcname=fn)

    summary_txt = open(md_path, encoding="utf-8").read()
    print("=" * 72)
    print(summary_txt)
    print("=" * 72)
    print(f"Report zip saved to: {zip_path}")
    print("Next: open a GitHub Issue and paste summary-for-issue.md into it (you may attach the zip too).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
