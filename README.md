# GTAV Runtime Dump

Objective-C runtime probe for a sideloaded iOS build of the GTA V port.

## What it does

When the dynamic library is loaded into the app process, it waits briefly and writes
`Documents/GTAV-runtime-map.txt`.

The report records the process, bundle identifier, executable, device and iOS version;
runtime classes named with the `MP`, `MPL` or `Macport` prefixes; class image, superclass
and instance size; direct ivars and offsets; properties; protocols; instance/class
methods; method type encodings; and implementation image/offset when `dladdr` resolves it.

It retries for up to approximately 32 seconds to allow application classes to appear.

## Build

The GitHub Actions workflow **Build GTAV Runtime Dump (iOS arm64)** compiles
`GTAVRuntimeDump.m` for physical iPhone/iPad devices using the iPhoneOS SDK.
Open the repository's **Actions** tab, select the latest run, then download the
`GTAVRuntimeDump-iOS-arm64` artifact after a successful build.

## Important: building is not installing

The workflow only compiles the library. It does not inject, sign or install it into GTA V.

For iOS to load it, the library must be placed inside the app bundle and loaded through a
valid Mach-O load command or another verified loader. The app's run paths must resolve
`@rpath/GTAVRuntimeDump.dylib`, and the app plus embedded library must be signed
consistently.

Do not replace `Menyoo.shv.dylib` with this diagnostic library: ABI compatibility has
not been established. Do not modify the production IPA or re-sign it until the actual
executable, current load commands, run paths and signing process have been inspected.

## Collect the report

After a correctly integrated and re-signed build is launched, export
`GTAV-runtime-map.txt` from the app's Documents directory and attach it for analysis.

## Scope and limitations

This is diagnostic only. It does not change launcher settings, add an "Automático" preset,
hook `MPLSetting`, or alter thermal/FPS behavior. It describes classes present in the
running process; it does not prove that any future hook or launcher modification is safe.
