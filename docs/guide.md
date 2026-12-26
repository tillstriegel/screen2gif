# Using screen2gif

## Record

1. Click **Area** (⌘1), **Window** (⌘2), or **Display** (⌘3). When prompted, allow screen recording in System Settings → Privacy & Security → Screen & System Audio Recording. Reopen the app if prompted.
2. Drag a rectangle on one display. Move it, resize from a corner, or type dimensions in points. Hold Shift to draw a square. Use the arrow keys to move by one point, or hold Shift for ten. Add Command to resize, or Command and Option to resize about the center.
3. Click **Record** or press Return. In window or display mode, click the target. Option-click a window to use its bounds as an adjustable area. Escape cancels selection.
4. Pause and resume from the floating controls or the menu bar. Click the square to stop and edit. The ellipsis menu can discard the current take and restart on the same target. The app excludes its own controls from display capture.

![The area picker with an adjustable rectangle, click highlights, and the Record button](screenshots/area.png)

Set pointer visibility and click highlights before recording. Click circles become part of the video. The gear opens recording quality, countdown, timed stop, shadow, and Finder options.

Enable global shortcuts in Settings to use ⌃⌥⌘1, ⌃⌥⌘2, and ⌃⌥⌘3 from any app. Press the shortcut again to stop. ⌃⌥⌘P pauses and resumes.

## Import

Drop files on the window, use Finder’s **Open With**, or press ⌘O. Multiple movies or GIFs become separate projects. Still images with matching dimensions form a sequence in natural filename order. Set **Image sequence speed** in Settings before importing. A GIF uses the delays stored in its frames.

Import creates a silent 30 fps editing copy. The original files stay in place. The built-in option accepts movies and images that macOS can decode. FFmpeg supports additional formats and provides manual GIF palette and dithering controls. If installed, FFmpeg is the default. Choose **Settings → Media processing → Built into macOS** to switch back.

## Edit

Click the filmstrip to seek. Drag across frames or move the green handles to select a range. Type seconds in the **In** and **Out** fields for precise cuts.

| Action | Shortcut or control |
| --- | --- |
| Play or pause | Space |
| Play only the selection | ⇧Space. Turn on the repeat button to loop it. |
| Step backward or forward | ← or → |
| Set the start or end at the playhead | I or O |
| Split at the playhead | ⌘B |
| Remove the selection | Delete or **Cut** |
| Keep only the selection | ⌘T or **Trim** |
| Duplicate the selection | ⌘D |
| Undo or redo | ⌘Z or ⇧⌘Z |

After a split, click a clip above the filmstrip to select it. Drag the clip to a new position and release at the insertion marker. **Move** also works on a range that crosses clip boundaries. **Speed** changes the selected material. Use **Select all** to change the whole recording.

Undo and redo restore the playhead and selection while you work on the current project. **Edit → Reset Edits** restores the source.

### Crop in pixels

Click **Crop** and drag on the preview. Drag inside the box to move it or drag a corner to resize it. Hold Shift to draw a square or keep the current proportions when resizing. The arrow keys move the crop by one pixel, or ten with Shift.

Enter X and Y from the top left, followed by width and height in source pixels. Click **Apply** or press Return. **Cancel** discards the adjustment. **Reset** removes the crop.

![Crop controls with pixel coordinates and a resizable grid over the selected region](screenshots/crop.png)

## Preview and save

1. Choose **Timeline** for the whole edit or **Selection** for the highlighted range. The duration beside **Export range** follows that choice. Exporting a selection keeps the entire timeline editable.
2. Choose a preset or adjust width and frame rate. **Size limit** retries at smaller widths. If the limit cannot be met, the existing destination stays intact. **Repeat** controls the number of additional plays. **End pause** holds the final frame on each play.
3. Press **⌘P** to inspect the encoded GIF, including its actual size, frame count, and duration per play. Use Space to pause, the arrow keys to step, and **100%** to see one screen pixel per GIF pixel. **Fit** brings the whole frame back into view.
4. **Copy GIF** (⌘C) copies the animated data for apps that accept GIFs. **Save GIF** writes the same bytes without encoding again. **Back to editor** discards the preview. You can also press **⌘E** in the editor to export directly.

For screen recordings with long pauses, try **Built into macOS** in Settings. It saves changes between frames and filters slight color variations from video compression. You can still step through every frame in the preview. Scrolling and full-screen motion usually need more space.

Use **Presets → Save current settings** to reuse width, frame rate, color options, size limit, and playback settings in other projects. Width is capped at the current crop or source width. A preset leaves the crop, selection, and export range alone. **Presets → Remove preset** leaves existing projects unchanged.

**Export MP4** uses the same range, edits, crop, width, and frame rate. Width and height round down to even pixels for video. GIF repeat, end pause, and file size limits apply only to GIFs.

## Library and local data

Drag the **GIF** or **MP4** badge in the library to share a saved export. You can also reveal, preview, copy, or share it from the editor. After an edit, **Show previous export** opens the earlier file in Finder. Export again to share the new edit.

The original movie can include parts you cut or cropped out. To find it, right-click the project and choose **Show source in Finder**. Closing the window leaves the menu bar item running. Use ⌘Q to quit.

Source movies, posters, and project settings live in `~/Library/Application Support/screen2gif/Library`. Treat recordings as sensitive. Removing a project moves its folder to the Trash. Original imports and separately saved exports are unaffected. FFmpeg uses temporary lossless movie files during export and needs free disk space. There is no audio capture or keyboard logging.

## Checks

- `./scripts/test.sh` runs the Swift Testing suites using Xcode or the standalone Command Line Tools.
- `swift run Checks` generates media locally and exercises both encoders when FFmpeg is installed. Use `--built-in-only` for macOS media processing alone or `--software-only` with FFmpeg to skip the Apple H.264 writer and native media checks.
- `./scripts/check-editor.sh` uses a temporary library and a private pasteboard. It checks selection playback, editing, clip drags, crop geometry, presets, preview, cancellation, and saving.
- `swift run Studio --check-selection` checks the area picker in an offscreen panel without recording the desktop.
- `swift run Studio --check-recording` requires a logged-in Mac. It records only the test app’s own solid-color window, checks pause handling and pixel colors, then encodes and reads a GIF. The test removes its temporary files.
