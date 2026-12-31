# GTA V iOS — Automatic launcher profile patch

This repository contains a guarded patcher for the supplied GTA V iOS launcher build.

## What it changes

It reuses the existing **Battery Saver** card and relabels it **Automatic**. For launcher GPU class 4 (A17 Pro / A18), it changes the preset's frame-rate ceiling from 24 FPS to 60 FPS while retaining the original conservative graphics baseline:

- 960×540 output
- MetalFX enabled, factor 2
- Anisotropic filtering 8×
- Draw distance 1000
- LOD 0.5 and population 0.3

The existing `autofps` launcher setting is initialized ON by the original app. The game's existing heat-aware frame limiter then lowers FPS when the device is hot (the original setting description specifies 40 FPS, or 30 FPS on a 60 Hz screen / in Low Power Mode) and restores the higher target after cooling. **No executable instructions, MacportAutoFrameLimit implementation, or other preset dictionaries are modified.**

## Important limitation

This is an **adaptive FPS profile**, not a dynamic graphics-quality controller. It keeps the conservative Battery Saver graphics values and lets the game's existing thermal FPS limiter manage heat. It does not change textures, resolution, shadows, or draw distance dynamically.

The patch targets the exact `libgtacompat.dylib` layout analyzed for the supplied build. It deliberately stops with an error if its expected bytes or dictionary structure do not match, instead of applying offsets blindly to another version.

## Build locally

Do not commit or publish the game's IPA in this repository. Keep your own legally obtained IPA locally.

```bash
python3 tools/patch_gtav_automatic.py GTAV-unsigned.ipa GTAV-Automatico.ipa
```

The script checks the source ZIP, validates the exact A17 Pro preset dictionary, applies only data/string changes inside `libgtacompat.dylib`, checks that the executable `__TEXT,__text` section is byte-identical, verifies that the only changed IPA entry is that dylib, and tests the final ZIP.

## Install

The modified binary invalidates the original code signature. Re-sign the app and nested code with your normal sideloading tool before installing. This repository does not provide a signing certificate or provisioning profile.

A successful static patch does not replace a device runtime test. Confirm the launcher displays **Automatic**, then test FPS under cool and warm conditions on the target iPhone.
