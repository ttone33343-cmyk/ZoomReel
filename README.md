# ZoomReel

A local macOS recorder that turns your clicks into smooth camera moves. Record
one window or the main display, then preview an automatic zoom and export an
MP4 or looping GIF. Milestone 1 is silent video only.

## Run locally

On Apple Silicon with macOS 14+ and the Command Line Tools:

```sh
./scripts/build-app.sh
./dist/ZoomReel.app/Contents/MacOS/ZoomReel --self-test
```

Double-click `dist/ZoomReel.app`. On first launch, choose **Open Settings** and
allow ZoomReel in **Privacy & Security → Screen & System Audio Recording**.
Reopen the app if macOS requests it. Use **Refresh capture targets** if a window
does not appear. Preview exports go to the Desktop.

The app is ad-hoc signed for local testing. No audio, network service or
third-party video dependencies are used.
