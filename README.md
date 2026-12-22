# screen2gif

A local screen recorder and GIF editor for macOS 15 or newer. It uses ScreenCaptureKit, AVFoundation and the installed FFmpeg executable. No account or network service is required.

## Run

Install Apple's Command Line Tools with Swift 6 and the macOS 15 SDK or newer. Install FFmpeg with Homebrew if needed.

```sh
brew install ffmpeg
./scripts/build.sh
open dist/screen2gif.app
```

The build creates an ad hoc signed application for this Mac. Keep it at a stable path. Rebuilding can cause macOS to ask for screen recording access again. FFmpeg needs the libx264, FFV1, palettegen and paletteuse components. The app checks /opt/homebrew/bin, /usr/local/bin and /opt/local/bin.

## Record

1. Click **Area** (⌘1), **Window** (⌘2) or **Display** (⌘3). Area and Display let you select before requesting access. When prompted, allow screen recording in System Settings → Privacy & Security → Screen & System Audio Recording. Reopen the app if prompted.
2. Drag a rectangle on one display. Move it, resize from a corner or type its dimensions in points. Hold Shift for a square. Click **Record** or press Return. In window or display mode, click the target. Option-click a window to use its bounds as an adjustable area. Escape cancels selection.
3. Pause and resume from the floating controls or the menu bar. Click the square to stop and edit. The ellipsis menu can discard the current take and restart on the same target. The app excludes its own controls from display capture.
4. Change the pointer and click buttons before you start. Click circles are part of the captured video. The gear opens recording quality, countdown, timed stop, shadow and Finder options.
5. Enable global shortcuts in Settings to use ⌃⌥⌘1, ⌃⌥⌘2 and ⌃⌥⌘3 from any app. Press the shortcut again to stop. ⌃⌥⌘P pauses and resumes.

## Edit and export

- Drop a video, GIF or image sequence on the window, or use ⌘O. Selecting multiple movies or GIFs creates separate projects. Still images form a sequence in natural filename order. Use matching image formats and dimensions. Import converts to a silent 30 fps editing copy.
- Click the filmstrip to seek. Drag across frames or move the two handles to select a range. Space plays or pauses. Left and right step through the preview.
- **Cut** removes the range. **Trim** keeps it. Speed changes apply to the selection. Select the whole timeline to speed up the full clip. Duplicate or move the selection to either end. Use ⌘Z and ⇧⌘Z for edit history in the current session. Edit → Reset Edits restores the source.
- Choose **Crop**, drag on the preview, then apply. **Reset** removes the crop.
- Choose a preset or adjust width, frame rate, palette and dithering. A size limit makes the encoder retry with smaller dimensions. A limit that cannot be met produces an error and leaves the destination unchanged. **Export GIF** (⌘E) shows the resulting size when complete. MP4 uses the same crop, edits, width and frame rate.
- Use **Preview exported GIF** to inspect the compressed animation and file size. Reveal, copy, drag or share the last export. Right-click a library item to rename it or find its source. Closing the window leaves the menu bar item running. Use ⌘Q to quit.

## Local data

Source movies, posters and project instructions are stored in `~/Library/Application Support/screen2gif/Library`. Treat recordings as sensitive. Removing a project moves its folder to the Trash. Original imports and separately saved exports are unaffected. Export uses temporary lossless video files and needs free disk space. There is no audio capture or keyboard logging.

## Checks

Run `swift run Checks` with FFmpeg installed. The checks generate their own media and do not record the desktop.

### Precise selections

- During area selection, arrows move by one point. Hold Shift for ten points. Add Command to resize, or Command and Option to resize about the center.
- In the editor, enter seconds in the In and Out fields or set them at the playhead with I and O. Split at the playhead with ⌘B. Select Clip selects the segment under the playhead. The Move menu also accepts the current playhead as a destination.
- To import from Finder, use Open With or drag media to screen2gif. The menu bar provides recording actions and recent projects.

### Additional checks

`swift run Checks --software-only` skips the Apple H.264 writer check for environments without a hardware encoder. To exercise ScreenCaptureKit on a logged-in Mac, run `swift run Studio --check-recording` in a debug build. This test opens its own solid-color window, requests only that process's content, records it, checks pause handling and pixel colors, then removes its temporary movie.

Run `swift run Studio --check-selection` to check the area picker in an off-screen panel. It verifies drag geometry, visible shading, mouse targets and toolbar layout without recording the desktop.
