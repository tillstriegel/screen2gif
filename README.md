# screen2gif

Record a screen area, window, or display on macOS and turn it into a GIF. Highlight clicks, cut out pauses, and speed up just the parts you select. Everything stays on your Mac.

![The screen2gif editor with a selected range on the timeline and GIF compression controls](docs/screenshots/editor.png)

## Build and run

Requires macOS 15 or later, Apple's Command Line Tools with Swift 6, and FFmpeg.

```sh
git clone https://github.com/tillstriegel/screen2gif.git
cd screen2gif
brew install ffmpeg
./scripts/build.sh
open dist/screen2gif.app
```

## Make a GIF

1. Press **⌘1** and drag to select an area. Click **Record** and allow screen recording when macOS asks.
2. Stop from the floating controls. Drag across the timeline to select a range. **Cut** removes it, **Trim** keeps it, and **Speed** changes its playback rate.
3. Press **⌘E** to export. For a smaller GIF, lower the frame rate or set a file size limit.

![The area picker with an adjustable rectangle, click highlights, and the Record button](docs/screenshots/area.png)

[Recording options, editing shortcuts, and local storage](docs/guide.md)
