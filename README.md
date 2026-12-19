# Astra

> **Windows preview · source only**
> A local test build triggered Microsoft Defender's `Behavior:Win32/DefenseEvasion.A!ml` detection. The cause remains unresolved. No Windows executable is published. The existing macOS release is separate.

A pixel-art night sky for macOS. Meteors enter white-hot, bend toward the Dock, and leave fading trails as they cool. One continuous sky spans your displays.

[Download for Apple silicon](https://github.com/Frosti80/Astra/releases/latest) · [Wallpaper gallery](docs/Gallery.md) · [Settings and configuration](docs/Settings.md)

<p align="center"><img src="docs/media/violet.gif" width="840" alt="Meteors crossing a violet spiral galaxy"></p>

## Get started

1. Download the macOS ZIP from [Releases](https://github.com/Frosti80/Astra/releases/latest), unzip it, and move Astra.app to Applications.
2. Launch Astra and click the sparkles in the menu bar. Choose **Settings** for a live preview, or **Open at Login** to start automatically.
3. Choose **Set Static Wallpaper on All Displays** if you want the same galaxy without meteors when Astra quits. This replaces the current macOS wallpaper on each display.

The release targets Apple silicon and macOS 13 or later. Tested on macOS 27.3. The app is ad hoc signed and has no Apple notarization. If macOS blocks the downloaded app, you can build it locally from the source below.

### Menu bar visibility

On recent macOS versions, open **System Settings → Menu Bar → Allow in the Menu Bar** and switch **Astra** off or on. Reopening the running app brings up Settings without changing that switch. See [Apple’s Menu Bar guide](https://support.apple.com/guide/mac-help/change-menu-bar-settings-mchlad96d366/mac).

### How it runs

Swift and Metal draw the scene at 16 fps by default. Each display pauses independently when macOS reports its wallpaper covered. Low Power Mode pauses animation, and **Pause on Battery Power** is optional. The previews use fixed paths so they loop. The live wallpaper generates new paths continuously.

## Build and test

On an Apple silicon Mac with Xcode or Swift and the macOS SDK installed, run these commands from the repository root.

```sh
./build.sh
open .build/Astra.app
```

The build produces a locally signed app. No third-party dependencies are required. Run the following tests in a graphical macOS session with Metal available. The first briefly opens the Settings window with isolated preferences.

```sh
.build/Astra.app/Contents/MacOS/Astra --check-settings
.build/Astra.app/Contents/MacOS/Astra --check-span
```
