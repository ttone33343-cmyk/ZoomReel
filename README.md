# ZoomReel

A 1.4 MB native macOS screen recorder that turns your clicks into smooth Screen Studio–style auto-zooms — zero timeline clutter, 100% local, free beta.

[**Download free beta**](https://github.com/ttone33343-cmyk/ZoomReel/releases/latest) · [Live Site](https://ttone33343-cmyk.github.io/ZoomReel/) · [Issues](https://github.com/ttone33343-cmyk/ZoomReel/issues)

![Illustrated ZoomReel workflow: record, auto-zoom on clicks, change the backdrop, and export](docs/assets/demo.gif)

## What it does

- **Record a window or the main display.** Choose Off, 1.6×, or 2.0× and let clicks drive the zooms. No timeline to edit.
- **Make the edges look good.** Preview four studio backdrops, adjust the corners, or turn zoom off before you export.
- **Export in one click.** Save an H.264 MP4 or a looping GIF to your Desktop.

![Illustrated ZoomReel preview with the Midnight Emerald backdrop and MP4 and GIF export controls](docs/assets/preview-studio.png)

*The visuals above are a simulated product demo, not a live screen recording.*

## Install the free beta

Requires **macOS 14 or later** on **Apple Silicon**.

1. Open [GitHub Releases](https://github.com/ttone33343-cmyk/ZoomReel/releases/latest), download **`ZoomReel-0.1.0-arm64.dmg`**, then drag **ZoomReel.app** to **Applications**.
2. The beta is not notarized. If Finder offers **Open** when you right-click **ZoomReel.app**, use it. Otherwise, try to open the app once, then go to **System Settings → Privacy & Security → Open Anyway** and confirm. If you've verified the download and prefer Terminal, the following clears quarantine for this app only:
   ```sh
   xattr -cr /Applications/ZoomReel.app
   ```
3. On first launch, choose **Open Settings** and allow ZoomReel under **Privacy & Security → Screen Recording** (called **Screen & System Audio Recording** on newer macOS versions). Reopen the app if prompted.

## Privacy

v0.1.0 records **silent video only**. It does not request microphone access or capture system audio. Recording and composition stay on your Mac, with Metal GPU acceleration when available. **No uploads, no telemetry.**

## Build from source

With Swift 6 and the Apple Command Line Tools:

```sh
./scripts/build-app.sh
```

Open `dist/ZoomReel.app`. Licensed under [MIT](LICENSE). Found a bug or have an idea? [Open an issue](https://github.com/ttone33343-cmyk/ZoomReel/issues).
