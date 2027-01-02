# screen2gif

Record an area, a window, or a display on your Mac. Cut pauses, point out each step, and check the compressed GIF before you share it. Recording and editing work offline.

[Download for Mac](https://github.com/tillstriegel/screen2gif/releases/latest/download/screen2gif-mac-arm64.zip) · [Installation](https://screen2gif.com/#install) · [Release notes and checksum](https://github.com/tillstriegel/screen2gif/releases/latest)

The ZIP is for Apple silicon Macs running macOS 15 or later. The public release is Developer ID signed and notarized by Apple. FFmpeg is optional.

![An animated postcard editor switches to dusk, adds a title, and saves the result. Three timed captions explain the steps.](docs/alpine-lake.gif)

## Get started

Open **Help → Getting Started…** to replay the introductory tutorial. Try the editable sample without granting any permissions. To record your screen, choose **Help → Screen Recording Setup…**, then open System Settings and drag screen2gif into the Screen & System Audio Recording list (or use **+**). Enable the switch and reopen if macOS asks. Granting access does not start recording.

## Try a six-second edit

1. Choose **Help → New Sample Project**. The app creates the Alpine Lake project shown above. You can try it without screen recording permission.
2. Click **Markup**, then select **Choose Dusk** in the list. Edit the caption or drag the ends of its bar above the filmstrip to change when it appears.
3. Press **⌘P** to preview the encoded GIF. Pause, turn on **Compare** and drag the divider to check the lettering. Choose **Copy GIF**, drag the title to another app, or click **Save GIF**.

## Build and run

Use macOS 15 or later and Apple’s Command Line Tools with Swift 6.

```sh
git clone https://github.com/tillstriegel/screen2gif.git
cd screen2gif
./scripts/build.sh
open dist/screen2gif.app
```

GIF, animated PNG, still PNG, numbered PNG sequences, and silent MP4 export work with macOS alone. Install FFmpeg with `brew install ffmpeg` for WebP export, manual GIF palette and dithering controls, and additional import formats. If FFmpeg is installed, the app selects it by default. Change this in **Settings → Media → Media processing**.

## Make your own recording

- Press **⌘1** and drag to select an area. Click **Record** and allow screen recording when macOS asks. You can also import files with **⌘O** or paste a screenshot with **⌘V**.
- Press the scissors button during recording to mark a new clip. Stop to edit. Drag across the filmstrip and press **⇧Space** to play only that part. Choose **Selection** under **Export range** to keep the rest of the recording out of the GIF.
- Use **Cover** to hide private details and check the result in Preview. **Save Project Copy** includes the full original, even the parts you cut, cropped, or covered. Share the exported animation if you only want people to see the result.

Open the [user guide](docs/guide.md) for recording controls, precise edits, file sizes, batch export, and recovery. Press **⌘K** in the app to find a shortcut.

## Updates

Install the notarized release manually if you are upgrading from an older ad hoc signed copy. For subsequent releases, use **Check for Updates…** in the application menu or menu bar. You can opt into automatic checks; installing an update always requires your choice. Update archives and the feed are signed; your app data remains local. See [the maintainer release procedure](docs/updates.md).
