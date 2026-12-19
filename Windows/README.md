# Astra for Windows · x64 preview

> **Windows preview · source only**
> A local test build triggered Microsoft Defender's `Behavior:Win32/DefenseEvasion.A!ml` detection. The cause remains unresolved. No Windows executable is published. The existing macOS release is separate.

Read [START-HERE.txt](START-HERE.txt) for the test procedure. The portable app embeds the shared galaxy texture, default JSON, and a Direct3D 11 compute shader generated from the Metal shader. Win32 draws the small rendered buffer with nearest-neighbor scaling. The shell adapter supports classic WorkerW and raised Progman layouts. Both depend on undocumented Explorer behavior and may need updates across Windows builds.

Run `./build.sh` from macOS with MinGW-w64 (x86_64), a C++17 host compiler, Python 3, curl, and shasum. The script fetches the pinned JSON header, generates HLSL, runs the host-side simulation tests and cross-compiles `.build/Astra.exe`. Install glslc for an additional HLSL syntax check. The checked-in icon can be regenerated with Python and Pillow.

Only the preview should be distributed for testing. Windows runtime testing is pending. The tray offers simple controls and JSON editing. Full-screen pause currently applies when one foreground window covers the entire display layout. Closing the app reveals the existing wallpaper. Static wallpaper generation and launch at login are not included.

Choose Settings in the tray for a modeless Win32 dialog with a live Direct3D preview. Apply and Save replace the portable JSON configuration. Cancel leaves the last saved settings unchanged.
