#!/usr/bin/env python3
"""Replace the GTA V iOS Quality card with Alta calidad for A17 Pro.

Keeps the class-4 graphics preset, selects the supported Frame Limiter Off value,
and adds VSync=Off to the preset by reusing the redundant FXAA_Enabled slot
(TAA remains enabled; app default FXAA is already false).
"""
import argparse, hashlib, os, struct, zipfile
from pathlib import Path

LIB = "Payload/GTAV.app/Frameworks/libgtacompat.dylib"
CF_START, CF_END, CF_STEP = 0x232D88, 0x24A7C8, 0x20
TITLE, SUBTITLE = 0x244328, 0x2443E8
AUTO_TITLE, AUTO_SUBTITLE = 0x2440C8, 0x244148
KEYS, VALUES, COUNT = 0x24D570, 0x24D608, 19
TEXT_OFF, TEXT_SIZE = 0x4000, 0x191694
ZERO, VSYNC = 0x2363E8, 0x23C6C8
NEW_TITLE, NEW_SUBTITLE = b"Alta calidad", b"Max 120 FPS"

def q(b, o): return struct.unpack_from("<Q", b, o)[0]
def putq(b, o, v): struct.pack_into("<Q", b, o, v)
def cf(b, o):
    p, n = q(b, o+16) & 0xffffffff, q(b, o+24) & 0xffffffff
    if p+n > len(b): raise ValueError(f"CFString out of bounds: {o:#x}")
    return p, n, bytes(b[p:p+n])
def cfmap(b):
    d = {}
    for o in range(CF_START, CF_END, CF_STEP):
        p, n = q(b,o+16)&0xffffffff, q(b,o+24)&0xffffffff
        if p and n <= 4096 and p+n <= len(b):
            d[o] = b[p:p+n].decode("utf-8","replace")
    return d
def dict_entries(b, kp, vp, n, sm):
    r=[]
    for i in range(n):
        kw, vw = q(b,kp+8*i), q(b,vp+8*i)
        k, v = kw&0xffffffff, vw&0xffffffff
        r.append((sm.get(k,""), sm.get(v,""), kp+8*i, vp+8*i, kw, vw))
    return r

def patch_lib(raw):
    if len(raw) != 3170976 or raw[:4] != b"\xcf\xfa\xed\xfe":
        raise ValueError("Unexpected libgtacompat.dylib build")
    b=bytearray(raw); sm=cfmap(b)
    if cf(b,AUTO_TITLE)[2] != b"Automatic" or cf(b,AUTO_SUBTITLE)[2] != b"Automatic: adapts FPS":
        raise ValueError("Automatic profile preimage mismatch")
    tp,tn,ts=cf(b,TITLE); sp,sn,ss=cf(b,SUBTITLE)
    if (tn,ts)!=(7,b"Quality") or (sp,sn,ss)!=(0x1ff36d,24,b"Quality: 900p, Very High"):
        raise ValueError("Quality label preimage mismatch")

    es=dict_entries(b,KEYS,VALUES,COUNT,sm)
    before={k:v for k,v,*_ in es}
    expected={
      "AnisotropicFiltering":"16","FXAA_Enabled":"false","GrassQuality":"2",
      "ParticleQuality":"2","PostFX":"2","ReflectionQuality":"2","SSAO":"2",
      "ShaderQuality":"2","ShadowQuality":"3","Shadow_SoftShadows":"2",
      "WaterQuality":"2","drawdistance":"0","limit":"3","lod":"1.0",
      "metalfx":"1","metalfxFactor":"1.5","population":"0.7",
      "res":"1600x900","taa":"1"
    }
    if before != expected: raise ValueError(f"Quality preset mismatch: {before}")
    if sm.get(ZERO)!="0" or sm.get(VSYNC)!="VSync":
        raise ValueError("Frame Limiter Off or VSync setting not found")

    limit=[e for e in es if e[0]=="limit"]
    fxaa=[e for e in es if e[0]=="FXAA_Enabled"]
    if len(limit)!=1 or len(fxaa)!=1: raise ValueError("Expected limit and FXAA entries")
    # Frame Limiter Off (0) plus explicit VSync Off (0) unlocks ProMotion pacing.
    putq(b,limit[0][3],(limit[0][5]&0xffffffff00000000)|ZERO)
    putq(b,fxaa[0][2],(fxaa[0][4]&0xffffffff00000000)|VSYNC)
    putq(b,fxaa[0][3],(fxaa[0][5]&0xffffffff00000000)|ZERO)

    # Two non-overlapping CFStrings reuse the old 24-character class-4 subtitle buffer.
    buf=NEW_TITLE+b"\0"+NEW_SUBTITLE+b"\0"
    if len(buf)>sn+1: raise ValueError("Label text does not fit reserved string buffer")
    b[sp:sp+len(buf)]=buf
    putq(b,TITLE+16,(q(b,TITLE+16)&0xffffffff00000000)|sp)
    putq(b,TITLE+24,len(NEW_TITLE))
    putq(b,SUBTITLE+16,(q(b,SUBTITLE+16)&0xffffffff00000000)|(sp+len(NEW_TITLE)+1))
    putq(b,SUBTITLE+24,len(NEW_SUBTITLE))

    # Validate final preset, original thermal code and Automatic card.
    sm=cfmap(b)
    after=dict_entries(b,KEYS,VALUES,COUNT,sm)
    ad={k:v for k,v,*_ in after}
    expected_after=dict(expected); expected_after.pop("FXAA_Enabled")
    expected_after.update({"VSync":"0","limit":"0"})
    if ad!=expected_after: raise ValueError(f"Patched Quality preset mismatch: {ad}")
    if cf(b,TITLE)[2]!=NEW_TITLE or cf(b,SUBTITLE)[2]!=NEW_SUBTITLE:
        raise ValueError("Alta calidad text validation failed")
    if cf(b,AUTO_TITLE)[2]!=b"Automatic" or cf(b,AUTO_SUBTITLE)[2]!=b"Automatic: adapts FPS":
        raise ValueError("Automatic profile changed unexpectedly")
    if raw[TEXT_OFF:TEXT_OFF+TEXT_SIZE] != b[TEXT_OFF:TEXT_OFF+TEXT_SIZE]:
        raise ValueError("Executable __TEXT,__text section changed")
    return bytes(b)

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("input_ipa",type=Path); ap.add_argument("output_ipa",type=Path)
    a=ap.parse_args(); tmp=a.output_ipa.with_suffix(a.output_ipa.suffix+".tmp")
    with zipfile.ZipFile(a.input_ipa) as src:
        bad=src.testzip()
        if bad: raise SystemExit(f"Input IPA CRC error: {bad}")
        original=src.read(LIB); patched=patch_lib(original); names=src.namelist()
        with zipfile.ZipFile(tmp,"w") as dst:
            dst.comment=src.comment
            for info in src.infolist():
                dst.writestr(info,patched if info.filename==LIB else src.read(info.filename))
    with zipfile.ZipFile(a.input_ipa) as old, zipfile.ZipFile(tmp) as new:
        bad=new.testzip()
        if bad: raise SystemExit(f"Output IPA CRC error: {bad}")
        if old.namelist()!=new.namelist() or new.namelist()!=names:
            raise SystemExit("IPA entry list changed")
        changed=[n for n in names if old.read(n)!=new.read(n)]
        if changed != [LIB]: raise SystemExit(f"Unexpected changed entries: {changed}")
        final=new.read(LIB); patch_lib_validate(final, original)
    os.replace(tmp,a.output_ipa)
    print("PATCH SUCCESS")
    print("Profile: Alta calidad")
    print("Graphics: A17 Pro class-4 Quality preset retained (1600x900, TAA, AF 16x)")
    print("Frame Limiter: Off; VSync: Off; ProMotion target: up to 120 Hz, not guaranteed")
    print("Thermal handling: original MacportAutoFrameLimit unchanged; autofps default remains On")
    print("Changed IPA entry:",LIB)
    print("SHA256:",hashlib.sha256(a.output_ipa.read_bytes()).hexdigest())

def patch_lib_validate(final, original):
    b=final; sm=cfmap(b)
    if cf(b,TITLE)[2]!=NEW_TITLE or cf(b,SUBTITLE)[2]!=NEW_SUBTITLE: raise ValueError("Final label mismatch")
    es=dict_entries(b,KEYS,VALUES,COUNT,sm); d={k:v for k,v,*_ in es}
    if d.get("limit")!="0" or d.get("VSync")!="0" or d.get("res")!="1600x900":
        raise ValueError(f"Final preset mismatch: {d}")
    if final[TEXT_OFF:TEXT_OFF+TEXT_SIZE] != original[TEXT_OFF:TEXT_OFF+TEXT_SIZE]:
        raise ValueError("Final executable text differs")

if __name__=="__main__": main()
