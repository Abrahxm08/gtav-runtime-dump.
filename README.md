# GTAV Runtime Diagnostic

This repository contains two diagnostic build targets. The Menyoo-slot replacement is
the intended route for the supplied IPA because the app already includes a ScriptHookV
plugin loader for `.shv.dylib` plugins.

## 1. Menyoo-slot replacement (intended route)

Source: `GTAVRuntimeDump_MenyooReplacement.m`

Workflow: **Build GTAV Menyoo diagnostic replacement**

Runner: `macos-15-intel` (Intel macOS; emits an iOS arm64 library)

Artifact: `GTAV-Menyoo-diagnostic-replacement-arm64`

The workflow builds an arm64 iOS dynamic library named `Menyoo.shv.dylib`. Its
Objective-C constructor waits for the launcher classes and writes
`Documents/GTAV-runtime-map.txt`. It exports a no-op `DllMain` for the plugin loader.

The original IPA supplied for this work contains:
- `Payload/GTAV.app/Frameworks/Menyoo.shv.dylib`
- `Payload/GTAV.app/Frameworks/ScriptHookV.dylib`
- ScriptHookV strings for `.shv.dylib`, `Menyoo.shv.dylib`, `DllMain`, `dlopen` and `dlsym`
- An exported `_DllMain` entry point in the original Menyoo plugin

This supports using the existing plugin slot rather than adding a new `LC_LOAD_DYLIB`
command. It is still a diagnostic build, not a full Menyoo replacement.

### Installation trade-off

Replacing `Payload/GTAV.app/Frameworks/Menyoo.shv.dylib` disables the Menyoo trainer
while this diagnostic library is installed. Keep the original plugin as a backup.
Replace only that file; do not replace `GTA5`, `ScriptHookV.dylib` or
`libgtacompat.dylib`. Re-sign the modified app and embedded code using the normal
sideloading process.

Do not install until the GitHub Actions run is **completed successfully** and the
artifact contains the dylib. A queued or failed run has no usable binary.

## 2. Standalone runtime probe (alternative route)

Source: `GTAVRuntimeDump.m`

Workflow: **Build GTAV Runtime Dump (iOS arm64)**

Artifact: `GTAVRuntimeDump-iOS-arm64`

This produces `GTAVRuntimeDump.dylib` with install name
`@rpath/GTAVRuntimeDump.dylib`. This is not a Menyoo plugin and must not replace
`Menyoo.shv.dylib`. It requires a separate, verified load method.

## Report contents

The runtime report records:
- Process, bundle identifier, executable, device and iOS version.
- `MPLauncherViewController`, `MPLTile`, `MPLSetting`, plus fallback `MP*`/`*Macport*` classes.
- Superclasses, instance sizes, ivars and offsets, properties, protocols.
- Instance/class methods, Objective-C type encodings, and implementation image/offsets.
- The important launcher selectors used by the next analysis stage.

The probe does not add an "Automático" preset, patch launcher behavior, or change the
thermal/FPS controller. The runtime map is required before designing those changes.
