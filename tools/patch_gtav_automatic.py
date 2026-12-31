#!/usr/bin/env python3
"""Patch the GTA V iOS Battery Saver card into an Automatic FPS preset.

Target: A17 Pro / A18, launcher GPU class 4 (fifth of seven preset rows).
The preset keeps its low-heat graphics baseline, raises its cool-state FPS ceiling
from 24 to 60, and relies on the game's existing autofps thermal limiter to
reduce FPS when hot / in Low Power Mode. No executable code is modified.
"""
from __future__ import annotations
import argparse
import os
import struct
import zipfile
from pathlib import Path

LIB_PATH = "Payload/GTAV.app/Frameworks/libgtacompat.dylib"
CF_START, CF_END, CF_STEP = 0x232D88, 0x24A7C8, 0x20
BATTERY_A17_DICT = 0x250BE8
TITLE_CF, DESC_CF, AUTOFPS_CF = 0x2440C8, 0x244148, 0x23C668
AUTO_LITERAL = 0x1F8532
NEW_DESC = b"Automatic: adapts FPS"


def q(data: bytes | bytearray, off: int) -> int:
    return struct.unpack_from("<Q", data, off)[0]


def putq(data: bytearray, off: int, value: int) -> None:
    struct.pack_into("<Q", data, off, value)


def cfmap(data: bytes | bytearray) -> dict[int, str]:
    out = {}
    for obj in range(CF_START, CF_END, CF_STEP):
        ptr, size = q(data, obj + 16) & 0xFFFFFFFF, q(data, obj + 24) & 0xFFFFFFFF
        if ptr and size <= 4096 and ptr + size <= len(data):
            out[obj] = bytes(data[ptr:ptr + size]).decode("utf-8", "replace")
    return out


def cfread(data: bytes | bytearray, obj: int) -> tuple[int, int, bytes]:
    ptr, size = q(data, obj + 16) & 0xFFFFFFFF, q(data, obj + 24) & 0xFFFFFFFF
    if ptr + size > len(data):
        raise ValueError(f"CFString {obj:#x} is out of bounds")
    return ptr, size, bytes(data[ptr:ptr + size])


def dict_items(data: bytes | bytearray, obj: int, strings: dict[int, str]):
    count = q(data, obj + 16)
    kp, vp = q(data, obj + 24) & 0xFFFFFFFF, q(data, obj + 32) & 0xFFFFFFFF
    if not 0 < count <= 64 or kp + count * 8 > len(data) or vp + count * 8 > len(data):
        raise ValueError(f"Unexpected NSDictionary layout at {obj:#x}")
    out = []
    for i in range(count):
        key = q(data, kp + 8 * i) & 0xFFFFFFFF
        value_word = q(data, vp + 8 * i)
        value = value_word & 0xFFFFFFFF
        out.append((strings.get(key, ""), strings.get(value, ""), vp + 8 * i, value_word))
    return out


def text_section(data: bytes) -> tuple[int, int]:
    """Return file offset/size of Mach-O __TEXT,__text."""
    if data[:4] != b"\xcf\xfa\xed\xfe":
        raise ValueError("Expected little-endian 64-bit Mach-O")
    ncmds, off = struct.unpack_from("<I", data, 16)[0], 32
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, off)
        if cmd == 0x19:
            nsects = struct.unpack_from("<I", data, off + 64)[0]
            so = off + 72
            for _ in range(nsects):
                sect = data[so:so + 16].split(b"\0", 1)[0]
                seg = data[so + 16:so + 32].split(b"\0", 1)[0]
                length = struct.unpack_from("<Q", data, so + 40)[0]
                fileoff = struct.unpack_from("<I", data, so + 48)[0]
                if seg == b"__TEXT" and sect == b"__text":
                    return fileoff, length
                so += 80
        off += size
    raise ValueError("Mach-O __TEXT,__text section not found")


def patch_library(raw: bytes) -> tuple[bytes, dict[str, str]]:
    if len(raw) < 0x250C00 or raw[:4] != b"\xcf\xfa\xed\xfe":
        raise ValueError("Unexpected libgtacompat.dylib format or size")
    data = bytearray(raw)
    strings = cfmap(data)

    title_ptr, title_len, title = cfread(data, TITLE_CF)
    desc_ptr, desc_len, desc = cfread(data, DESC_CF)
    auto_ptr, auto_len, auto = cfread(data, 0x23A8C8)
    _, _, autofps = cfread(data, AUTOFPS_CF)
    if (title_ptr, title_len, title) != (0x1FF144, 13, b"Battery Saver"):
        raise ValueError("Battery Saver title preimage mismatch")
    if (desc_ptr, desc_len, desc) != (0x1FF173, 24, b"Battery Saver: runs cool"):
        raise ValueError("Battery Saver subtitle preimage mismatch")
    if (auto_ptr, auto_len, auto) != (AUTO_LITERAL, 9, b"Automatic"):
        raise ValueError("Existing Automatic literal does not match")
    if autofps != b"autofps":
        raise ValueError("Existing autofps setting not found")

    entries = dict_items(data, BATTERY_A17_DICT, strings)
    values = {key: value for key, value, _, _ in entries}
    expected = {
        "AnisotropicFiltering": "8", "drawdistance": "1000", "limit": "1",
        "lod": "0.5", "metalfx": "1", "metalfxFactor": "2",
        "population": "0.3", "res": "960x540",
    }
    if values != expected:
        raise ValueError(f"A17 Pro Battery Saver settings changed: {values}")
    limit = [entry for entry in entries if entry[0] == "limit"]
    if len(limit) != 1:
        raise ValueError("Expected one limit field in the A17 Pro preset")

    six_cf = next((obj for obj, value in strings.items() if value == "6"), None)
    if six_cf is None or cfread(data, six_cf)[2] != b"6":
        raise ValueError("Existing FPS value 6 not found")
    _, _, slot, old_word = limit[0]
    putq(data, slot, (old_word & 0xFFFFFFFF00000000) | six_cf)

    title_word = q(data, TITLE_CF + 16)
    putq(data, TITLE_CF + 16, (title_word & 0xFFFFFFFF00000000) | AUTO_LITERAL)
    putq(data, TITLE_CF + 24, 9)

    if len(NEW_DESC) > desc_len:
        raise ValueError("New subtitle exceeds original string buffer")
    data[desc_ptr:desc_ptr + len(NEW_DESC)] = NEW_DESC
    putq(data, DESC_CF + 24, len(NEW_DESC))

    post = cfmap(data)
    post_values = {k: v for k, v, _, _ in dict_items(data, BATTERY_A17_DICT, post)}
    if post_values.get("limit") != "6":
        raise ValueError("FPS ceiling did not update to 60")
    if cfread(data, TITLE_CF)[2] != b"Automatic" or cfread(data, DESC_CF)[2] != NEW_DESC:
        raise ValueError("Post-patch profile labels did not validate")
    if cfread(data, AUTOFPS_CF)[2] != b"autofps":
        raise ValueError("autofps setting was changed")
    if data[:0x800] != raw[:0x800]:
        raise ValueError("Mach-O header/load commands changed unexpectedly")
    aoff, alen = text_section(raw)
    boff, blen = text_section(bytes(data))
    if (aoff, alen) != (boff, blen) or raw[aoff:aoff + alen] != data[boff:boff + blen]:
        raise ValueError("Executable __TEXT,__text section changed")

    return bytes(data), {
        "target": "A17 Pro / A18 GPU class 4",
        "profile": "Automatic",
        "FPS": "60 FPS ceiling while cool; existing thermal limiter lowers it when hot",
        "base_graphics": "same conservative Battery Saver values (960x540, MetalFX, AF 8x, draw distance 1000)",
        "thermal_setting": "autofps defaults ON; setting and MacportAutoFrameLimit left untouched",
        "code_changes": "none; only preset data and strings changed",
        "limit_slot": hex(slot),
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input_ipa", type=Path)
    parser.add_argument("output_ipa", type=Path)
    args = parser.parse_args()
    if not args.input_ipa.is_file():
        parser.error(f"Input IPA not found: {args.input_ipa}")
    args.output_ipa.parent.mkdir(parents=True, exist_ok=True)
    tmp = args.output_ipa.with_suffix(args.output_ipa.suffix + ".tmp")

    with zipfile.ZipFile(args.input_ipa, "r") as src:
        bad = src.testzip()
        if bad:
            raise SystemExit(f"Input IPA CRC error: {bad}")
        try:
            raw_lib = src.read(LIB_PATH)
        except KeyError:
            raise SystemExit(f"Missing {LIB_PATH}")
        patched, report = patch_library(raw_lib)
        names = src.namelist()
        with zipfile.ZipFile(tmp, "w") as dst:
            dst.comment = src.comment
            for item in src.infolist():
                payload = patched if item.filename == LIB_PATH else src.read(item.filename)
                dst.writestr(item, payload)

    with zipfile.ZipFile(tmp, "r") as check, zipfile.ZipFile(args.input_ipa, "r") as original:
        bad = check.testzip()
        if bad:
            tmp.unlink(missing_ok=True)
            raise SystemExit(f"Output IPA CRC error: {bad}")
        if check.namelist() != names or original.namelist() != names:
            tmp.unlink(missing_ok=True)
            raise SystemExit("IPA entry list changed unexpectedly")
        changed = [name for name in names if check.read(name) != original.read(name)]
        if changed != [LIB_PATH]:
            tmp.unlink(missing_ok=True)
            raise SystemExit(f"Unexpected changed IPA entries: {changed}")
        final_lib = check.read(LIB_PATH)
        post_map = cfmap(final_lib)
        final_values = {k: v for k, v, _, _ in dict_items(final_lib, BATTERY_A17_DICT, post_map)}
        if cfread(final_lib, TITLE_CF)[2] != b"Automatic" or final_values.get("limit") != "6":
            tmp.unlink(missing_ok=True)
            raise SystemExit("Final IPA embedded dylib validation failed")
    os.replace(tmp, args.output_ipa)
    print("PATCH SUCCESS")
    for key, value in report.items():
        print(f"{key}: {value}")
    print(f"Output: {args.output_ipa} ({args.output_ipa.stat().st_size} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
