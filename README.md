# screen2gif

Record a screen area, window, or display on macOS and turn it into a GIF. Cut out pauses, drag clips into order, and preview the compressed animation before you save it. Everything stays on your Mac.

![The screen2gif editor with three clips and a selection set to double speed](docs/screenshots/editor.png)

## Build and run

Use macOS 15 or later and Apple’s Command Line Tools with Swift 6.

```sh
git clone https://github.com/tillstriegel/screen2gif.git
cd screen2gif
./scripts/build.sh
open dist/screen2gif.app
```

The app can record, import, and export with the tools built into macOS. For more import formats and manual GIF palette and dithering controls, install FFmpeg with `brew install ffmpeg`. The app uses FFmpeg when available. Change this in **Settings → Media processing**.

## Make a GIF

1. Press **⌘1** and drag to select an area. Click **Record** and allow screen recording when macOS asks. You can also drop a movie, GIF, or image sequence into the editor.
2. Stop the recording. Drag across the timeline to select a range. Use **⇧Space** to play it. Choose **Selection** under **Export range** to export just that part and keep the rest of the recording.
3. Press **⌘P** to preview the encoded GIF. Check its size, step through frames, then choose **Copy GIF** or **Save GIF**. Press **⌘E** to skip the preview and save directly.

![GIF preview with frame controls, file size, dimensions, and copy and save buttons](docs/screenshots/preview.png)

[Recording options, editing shortcuts, presets, and local storage](docs/guide.md)
