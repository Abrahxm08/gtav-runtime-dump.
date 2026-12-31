# GTA V iOS — Alta calidad profile

This patcher layers on the **GTAV-Automatico.ipa** build produced by the Automatic-profile patcher.

## What the A17 Pro profile does

It renames the existing class-4 **Quality** card to **Alta calidad** and displays **Max 120 FPS**. It keeps the device's class-4 Quality settings: 1600×900, TAA enabled, anisotropic filtering 16×, and the highest graphics values already assigned by this launcher to GPU class 4.

It changes the Frame Limiter to the launcher's valid **Off** value and explicitly sets **VSync Off**. This removes the fixed 30/60 FPS cap so an iPhone 15 Pro with a 120 Hz ProMotion display can attempt to run at up to 120 frames per second. The launcher's own text describes 90/120 FPS as experimental and warns that they can increase heat and battery drain. Therefore, 120 FPS is a ceiling/target, not a guarantee of sustained performance.

The patch reuses the existing `FXAA_Enabled` dictionary slot for `VSync=0`. TAA stays enabled, and the app's base default for FXAA is already false. It does not alter the number of dictionary entries, Mach-O load commands, or executable `__TEXT,__text` instructions.

The existing default `autofps=1` remains in place, and the original `MacportAutoFrameLimit` implementation is untouched. This profile does not dynamically lower graphics quality; it only unlocks frame pacing while retaining the class-4 Quality graphics values.

## Build

Keep the IPA locally; do not commit it to this repository.

```bash
python3 tools/patch_gtav_high_quality.py GTAV-Automatico.ipa GTAV-Alta-Calidad.ipa
```

The patcher stops if the expected analyzed build, profile dictionary, CFStrings, or previous Automatic patch do not match. It verifies the final ZIP and ensures that only `libgtacompat.dylib` changed.

## Installation

The modified dylib invalidates the IPA's existing code signature. Re-sign the full app and nested code with your normal sideloading tool before installation. Static validation does not prove runtime behavior; test on the target device. If 120 FPS causes excessive heat or instability, use a 60 FPS limiter in the game's settings.
