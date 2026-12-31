#!/usr/bin/env python3
"""Small helper for the Rommel v1.1 -> CMP30HX display bridge.

This file contains no third-party binaries and does not redistribute the
Rommel package.  It only:

  * extracts the eight `payload/*` files from an official
    `CMP30HXUnlocker-v1.1.exe` (verifying the official SHA-256),
  * computes the normalized PE hash of a signed/unsigned EFI so a locally
    signed copy can be matched against the official payload, and
  * manages the dedicated UEFI boot entry for the bridge (read/write NVRAM
    through the repository's MIT-licensed `scripts/uefi_boot_helper.py`).

Run with `python rommel_bridge.py --help`.
"""
from __future__ import annotations

import argparse
import hashlib
import io
import json
import struct
import sys
import zipfile
from pathlib import Path

OFFICIAL_EXE_SHA256 = (
    "05ce48fceea1598ab70f6c10906c23b77ce4adccd34b6ca9972e7ff14b9431e0"
)

# entry name in the embedded ZIP -> (basename written to ESP, size, sha256)
PAYLOAD_FILES = {
    "payload/booter_load_tu11x.bin": (
        "booter_load_tu11x.bin",
        58968,
        "2e78e446825e344542f2286d571ef3e05d0cf5af22fa22facfac6a0220ccfdbc",
    ),
    "payload/BOOTX64.EFI": (
        "BOOTX64.EFI",
        1522688,
        "adbca749252af1a885f736bf29158c32611d97f5a8269ad324573089ba12fb7f",
    ),
    "payload/fwimage_tu11x.bin": (
        "fwimage_tu11x.bin",
        29339080,
        "c10c2866e360154e822087957bc4269168e44f8d45922110e67fd751355806f9",
    ),
    "payload/fwsignature_tu11x.bin": (
        "fwsignature_tu11x.bin",
        4096,
        "c94c6cb3e5fbcca06b12db6aaebacf1ca1dead2fb8aa66e21836d8a0340ab89e",
    ),
    "payload/gsp_boot_desc_tu11x.bin": (
        "gsp_boot_desc_tu11x.bin",
        76,
        "9e7cca2cfdc5ce601b0adba39967850046108df6c2d23fff95578ca3f0ccbe01",
    ),
    "payload/gsp_boot_tu11x.bin": (
        "gsp_boot_tu11x.bin",
        24576,
        "de676bae28a480011d3d012db14bef539324e62a841a9627863c689bea168af3",
    ),
    "payload/sec2_bl_tu11x.bin": (
        "sec2_bl_tu11x.bin",
        768,
        "f21f1cfbb8fffa8067685314367fc4c50f3f84dd99eda7c19db4292d9269b9d9",
    ),
    "payload/v67-tu11x-four-plm.bin": (
        "v67-tu11x-four-plm.bin",
        64000,
        "56e5addb843e5562db9fa7b6dade7b2badea08b4d03822bccabcd09c26ced9d8",
    ),
}

DEFAULT_EFI_PATH = r"\EFI\CMP30HX\CMP30HX.EFI"
DEFAULT_DESC = "CMP30HX Rommel Display Chain"


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def find_embedded_zip(data: bytes):
    """Locate the embedded ZIP inside the single-file Rommel exe."""
    search_end = len(data)
    while True:
        eocd = data.rfind(b"PK\x05\x06", 0, search_end)
        if eocd < 0:
            raise ValueError("embedded ZIP end-of-central-directory not found")
        try:
            if eocd + 22 > len(data):
                raise ValueError("truncated EOCD")
            disk, cd_disk, n_disk, n_total, cd_size, cd_off, comment_len = (
                struct.unpack_from("<HHHHIIH", data, eocd + 4)
            )
            if disk != 0 or cd_disk != 0 or n_disk != n_total:
                raise ValueError("multi-disk ZIP is not supported")
            if comment_len != 0:
                raise ValueError("non-empty ZIP comment is not supported")
            cd_start = eocd - cd_size
            zip_start = cd_start - cd_off
            if zip_start < 0 or cd_start < 0:
                raise ValueError("invalid ZIP offsets")
            if data[zip_start : zip_start + 4] != b"PK\x03\x04":
                raise ValueError("embedded ZIP local header not found")
            zip_end = eocd + 22 + comment_len
            if zip_end > len(data):
                raise ValueError("truncated ZIP")
            return data[zip_start:zip_end], zip_start, zip_end
        except (ValueError, struct.error):
            search_end = eocd


def cmd_extract(args: argparse.Namespace) -> int:
    exe = Path(args.exe).resolve()
    if not exe.is_file():
        print(f"ERROR: unlocker exe not found: {exe}", file=sys.stderr)
        return 2
    data = exe.read_bytes()
    exe_sha = sha256_bytes(data)
    if not args.allow_unverified_hash and exe_sha.lower() != OFFICIAL_EXE_SHA256:
        print(
            "ERROR: CMP30HXUnlocker-v1.1.exe SHA-256 mismatch\n"
            f"  got:      {exe_sha}\n"
            f"  expected: {OFFICIAL_EXE_SHA256}\n"
            "Pass --allow-unverified-hash only if you intentionally use a "
            "different build.",
            file=sys.stderr,
        )
        return 3

    zdata, zip_start, zip_end = find_embedded_zip(data)
    out_dir = Path(args.out).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    extracted = []
    ignored = []
    with zipfile.ZipFile(io.BytesIO(zdata)) as zf:
        names = set(zf.namelist())
        missing = sorted(set(PAYLOAD_FILES) - names)
        if missing:
            print(f"ERROR: embedded ZIP is missing payload entries: {missing}", file=sys.stderr)
            return 4
        for entry, (basename, expected_size, expected_sha) in PAYLOAD_FILES.items():
            raw = zf.read(entry)
            got_sha = sha256_bytes(raw)
            if len(raw) != expected_size or got_sha != expected_sha:
                print(
                    f"ERROR: payload check failed for {entry}\n"
                    f"  size: {len(raw)} (expected {expected_size})\n"
                    f"  sha256: {got_sha} (expected {expected_sha})",
                    file=sys.stderr,
                )
                return 5
            dest = out_dir / basename
            dest.write_bytes(raw)
            extracted.append(
                {
                    "entry": entry,
                    "name": basename,
                    "path": str(dest),
                    "size": len(raw),
                    "sha256": got_sha,
                }
            )
        ignored = sorted(n for n in names if n not in PAYLOAD_FILES)

    print(
        json.dumps(
            {
                "exe": str(exe),
                "exe_sha256": exe_sha,
                "zip_start": zip_start,
                "zip_end": zip_end,
                "payload": extracted,
                "ignored_entries": ignored,
            },
            ensure_ascii=False,
            indent=2,
        )
    )
    return 0


def cmd_pe_hash(args: argparse.Namespace) -> int:
    path = Path(args.file).resolve()
    if not path.is_file():
        print(f"ERROR: file not found: {path}", file=sys.stderr)
        return 2
    b = path.read_bytes()
    raw_sha = sha256_bytes(b)
    if len(b) < 0x40 or b[:2] != b"MZ":
        print(f"ERROR: not a PE image: {path}", file=sys.stderr)
        return 3
    pe_off = struct.unpack_from("<I", b, 0x3C)[0]
    if pe_off + 24 > len(b) or b[pe_off : pe_off + 4] != b"PE\x00\x00":
        print(f"ERROR: invalid PE header: {path}", file=sys.stderr)
        return 3
    opt = pe_off + 24
    if opt + 2 > len(b):
        print(f"ERROR: truncated PE optional header: {path}", file=sys.stderr)
        return 3
    magic = struct.unpack_from("<H", b, opt)[0]
    if magic == 0x20B:
        dd = opt + 112
    elif magic == 0x10B:
        dd = opt + 96
    else:
        print(f"ERROR: unsupported PE optional-header magic 0x{magic:x}", file=sys.stderr)
        return 3
    if dd + 40 > len(b):
        print(f"ERROR: truncated PE data directory: {path}", file=sys.stderr)
        return 3
    cert_off, cert_size = struct.unpack_from("<II", b, dd + 32)
    end = cert_off if cert_size else len(b)
    if end > len(b) or (cert_size and cert_off + cert_size > len(b)):
        print(f"ERROR: invalid PE security directory: {path}", file=sys.stderr)
        return 3
    norm = bytearray(b[:end])
    struct.pack_into("<I", norm, opt + 64, 0)  # PE checksum
    struct.pack_into("<II", norm, dd + 32, 0, 0)  # security directory entry
    print(
        json.dumps(
            {
                "file": str(path),
                "size": len(b),
                "raw_sha256": raw_sha,
                "normalized_sha256": sha256_bytes(bytes(norm)),
                "signed": bool(cert_size),
                "cert_size": cert_size,
            },
            ensure_ascii=False,
            indent=2,
        )
    )
    return 0


# ---------------------------------------------------------------------------
# UEFI boot entry helpers (delegated to scripts/uefi_boot_helper.py)
# ---------------------------------------------------------------------------

def _load_boot_helper():
    repo_root = Path(__file__).resolve().parents[2]
    scripts_dir = repo_root / "scripts"
    if str(scripts_dir) not in sys.path:
        sys.path.insert(0, str(scripts_dir))
    import uefi_boot_helper as h  # type: ignore

    return h


def _read_order(h):
    raw = h.read_var("BootOrder")
    if not raw:
        return []
    return list(struct.unpack(f"<{len(raw) // 2}H", raw))


def _extract_file_path(fpl: bytes) -> str:
    pos = 0
    while pos + 4 <= len(fpl):
        t, st, length = struct.unpack_from("<BBH", fpl, pos)
        if length < 4 or pos + length > len(fpl):
            break
        if t == 0x04 and st == 0x04:
            raw = fpl[pos + 4 : pos + length]
            return raw.decode("utf-16le", errors="replace").rstrip("\x00")
        if t == 0x7F and st == 0xFF:
            break
        pos += length
    return ""


def _read_slots(h):
    slots = []
    for i in range(16):
        raw = h.read_var(f"Boot{i:04X}")
        if raw is None:
            continue
        try:
            attrs, desc, fpl = h.parse_load_option(raw)
            path = _extract_file_path(fpl)
        except Exception as exc:  # malformed NVRAM entry: report, do not touch
            slots.append({"slot": i, "error": str(exc)})
            continue
        slots.append({"slot": i, "desc": desc, "path": path, "bytes": len(raw)})
    return slots


def _boot_status(args: argparse.Namespace) -> int:
    h = _load_boot_helper()
    h.enable_sysenv_priv()
    order = _read_order(h)
    bn = h.read_var("BootNext")
    boot_next = struct.unpack("<H", bn)[0] if bn and len(bn) == 2 else None
    slots = _read_slots(h)
    if args.json:
        print(
            json.dumps(
                {
                    "boot_order": [f"Boot{x:04X}" for x in order],
                    "boot_next": f"Boot{boot_next:04X}" if boot_next is not None else None,
                    "slots": slots,
                },
                ensure_ascii=False,
                indent=2,
            )
        )
    else:
        print("BootOrder:", [f"Boot{x:04X}" for x in order])
        print("BootNext :", f"Boot{boot_next:04X}" if boot_next is not None else None)
        for s in slots:
            if "error" in s:
                print(f"  Boot{s['slot']:04X}: ERROR {s['error']}")
            else:
                print(f"  Boot{s['slot']:04X}: desc={s['desc']!r} path={s['path']!r}")
    return 0


def _find_our_slots(slots, desc):
    return [s["slot"] for s in slots if "error" not in s and s.get("desc") == desc]


def _boot_install(args: argparse.Namespace) -> int:
    h = _load_boot_helper()
    h.enable_sysenv_priv()
    order = _read_order(h)
    slots = _read_slots(h)
    ours = _find_our_slots(slots, args.desc)

    target = ours[0] if ours else None
    if target is None:
        for cand in range(16):
            if cand in order:
                continue
            if not any(s["slot"] == cand for s in slots):
                target = cand
                break
    if target is None:
        for cand in range(16):
            if not any(s["slot"] == cand for s in slots):
                target = cand
                break
    if target is None:
        raise RuntimeError("no free BootXXXX slot found")

    if args.mode == "persist":
        new_order = [target] + [
            x for x in order if x != target and x not in set(ours)
        ]
    else:
        new_order = list(order)

    if args.dry_run:
        print(
            json.dumps(
                {
                    "mode": args.mode,
                    "dry_run": True,
                    "slot": f"Boot{target:04X}",
                    "efi_path": args.efi_path,
                    "desc": args.desc,
                    "old_order": [f"Boot{x:04X}" for x in order],
                    "new_order": [f"Boot{x:04X}" for x in new_order],
                    "boot_next": f"Boot{target:04X}",
                },
                ensure_ascii=False,
                indent=2,
            )
        )
        return 0

    hd_node = h.find_esp_hd_node()
    opt = h.build_load_option(hd_node, args.desc, args.efi_path)
    h.write_var(f"Boot{target:04X}", opt)
    if h.read_var(f"Boot{target:04X}") != opt:
        raise RuntimeError(f"Boot{target:04X} readback failed")
    if new_order != order:
        h.write_var("BootOrder", struct.pack(f"<{len(new_order)}H", *new_order))
        if _read_order(h) != new_order:
            raise RuntimeError("BootOrder readback failed")
    h.write_var("BootNext", struct.pack("<H", target))
    bn = h.read_var("BootNext")
    if not bn or len(bn) != 2 or struct.unpack("<H", bn)[0] != target:
        raise RuntimeError("BootNext readback failed")
    print(
        json.dumps(
            {
                "mode": args.mode,
                "slot": f"Boot{target:04X}",
                "efi_path": args.efi_path,
                "desc": args.desc,
                "boot_order": [f"Boot{x:04X}" for x in _read_order(h)],
                "boot_next": f"Boot{target:04X}",
            },
            ensure_ascii=False,
            indent=2,
        )
    )
    return 0


def _boot_remove(args: argparse.Namespace) -> int:
    h = _load_boot_helper()
    h.enable_sysenv_priv()
    order = _read_order(h)
    slots = _read_slots(h)
    ours = set(_find_our_slots(slots, args.desc))
    new_order = [x for x in order if x not in ours]
    bn = h.read_var("BootNext")
    boot_next = struct.unpack("<H", bn)[0] if bn and len(bn) == 2 else None
    clear_next = boot_next in ours

    if args.dry_run:
        print(
            json.dumps(
                {
                    "dry_run": True,
                    "our_slots": [f"Boot{x:04X}" for x in sorted(ours)],
                    "old_order": [f"Boot{x:04X}" for x in order],
                    "new_order": [f"Boot{x:04X}" for x in new_order],
                    "clear_boot_next": clear_next,
                },
                ensure_ascii=False,
                indent=2,
            )
        )
        return 0

    if new_order != order:
        h.write_var("BootOrder", struct.pack(f"<{len(new_order)}H", *new_order))
        if _read_order(h) != new_order:
            raise RuntimeError("BootOrder readback failed")
    if clear_next:
        h.write_var("BootNext", b"")
        if h.read_var("BootNext") not in (None, b""):
            raise RuntimeError("BootNext clear failed")
    print(
        json.dumps(
            {
                "removed_from_order": [f"Boot{x:04X}" for x in sorted(ours)],
                "boot_order": [f"Boot{x:04X}" for x in _read_order(h)],
                "cleared_boot_next": clear_next,
            },
            ensure_ascii=False,
            indent=2,
        )
    )
    return 0


def build_parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(description=__doc__)
    sub = ap.add_subparsers(dest="command", required=True)

    ex = sub.add_parser("extract", help="extract official payload/* from the Rommel exe")
    ex.add_argument("--exe", required=True, help="path to CMP30HXUnlocker-v1.1.exe")
    ex.add_argument("--out", required=True, help="output directory for payload files")
    ex.add_argument(
        "--allow-unverified-hash",
        action="store_true",
        help="allow an exe whose SHA-256 differs from the official v1.1.0 release",
    )
    ex.set_defaults(func=cmd_extract)

    ph = sub.add_parser("pe-hash", help="compute raw and normalized PE SHA-256")
    ph.add_argument("--file", required=True, help="PE/EFI file to inspect")
    ph.set_defaults(func=cmd_pe_hash)

    boot = sub.add_parser("boot", help="manage the bridge UEFI boot entry")
    bsub = boot.add_subparsers(dest="boot_command", required=True)

    def add_common(p):
        p.add_argument("--efi-path", default=DEFAULT_EFI_PATH)
        p.add_argument("--desc", default=DEFAULT_DESC)
        p.add_argument("--json", action="store_true")

    st = bsub.add_parser("status", help="read-only BootOrder/BootNext report")
    add_common(st)
    st.set_defaults(func=_boot_status)

    for mode, help_text in (
        ("arm-oneshot", "set one-shot BootNext; leave BootOrder unchanged"),
        ("persist", "put the bridge slot first in BootOrder and set BootNext"),
    ):
        p = bsub.add_parser(mode, help=help_text)
        add_common(p)
        p.add_argument("--dry-run", action="store_true")
        p.set_defaults(func=_boot_install, mode=mode)

    rm = bsub.add_parser("remove", help="remove bridge slot from BootOrder and clear BootNext")
    add_common(rm)
    rm.add_argument("--dry-run", action="store_true")
    rm.set_defaults(func=_boot_remove)

    return ap


def main() -> int:
    ap = build_parser()
    args = ap.parse_args()
    try:
        return int(args.func(args))
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
