# Using screen2gif

Try **Help → New Sample Project** to edit the [Alpine Lake example](alpine-lake.gif). Press **⌘K** to look up shortcuts while you work.

[Record](#record) · [Import](#import) · [Edit](#edit) · [Markup](#markup) · [Export](#preview-and-save) · [Projects](#manage-projects) · [Recovery](#recover-your-work) · [Checks](#checks)

## Record

1. If screen recording access is not yet granted, open **Help → Screen Recording Setup…** or choose a recording mode. Open **System Settings → Privacy & Security → Screen & System Audio Recording**, drag the screen2gif icon from the floating guide into the list (or use **+** and select screen2gif in Applications), and turn on the switch. Reopen if macOS asks. Return to screen2gif and check access before choosing **Area** (⌘1), **Window** (⌘2), or **Display** (⌘3). Granting access does not start a recording.
2. For an area, drag on one display. Hold Shift to draw a square. For a window or display, click the target. Option-click a window to turn its bounds into an adjustable area.
3. In area mode, click **Record** or press Return. Escape closes the picker. If permission is missing when you start recording or choose a window, the picker closes and opens the setup guide.
4. Use the floating controls or the menu bar to pause, resume, or stop. Stop opens the editor. Closing the editor leaves screen2gif in the menu bar. Press **⌘Q** to quit.

### Reuse an area

The width and height fields use screen points. Open **Area sizes and pins** for exact output sizes in pixels, such as 1280 × 720. The menu shows sizes that fit the display at the current Retina setting. **Pin This Area** saves its position and size on that display.

Move the box with the arrow keys. Add ⌘ to resize and ⌥⌘ to resize from the center. Hold Shift for ten points at a time.

### Split a recording or take another one

- Click the scissors to start a new clip in the same project. **Undo Last Split** removes the most recent boundary.
- Choose **Save and Record Again** for a separate take on the same target. To start over without saving this take, use the discard option and confirm.
- Choose **Stop and Preview GIF** or **Stop and Copy GIF** to use the default export preset. The recording stays in the library even if you cancel the export.

Set pointer visibility, click highlights, frame rate, countdown, timed stop, and window shadows in **Settings → Recording**. A click highlight becomes part of the recording. If the screen goes to sleep, the app cancels a pending selection or countdown. It pauses an active recording until you resume it.

Open **Recording options** or the menu bar icon to check the movie size and free disk space. The controls warn you below 500 MB free. Below 64 MB, the recorder stops an active take and tries to save it. A paused take stays paused so you can free space before resuming.

Use **Settings → Shortcuts** to enable or change the global shortcuts. The defaults are ⌃⌥⌘1, ⌃⌥⌘2, and ⌃⌥⌘3 for capture and ⌃⌥⌘P for pause or resume. Press a capture shortcut again to stop. You can also assign keys for splitting and copying a GIF.

## Import

Press **⌘O**, drop files on the window or menu bar icon, or use Finder’s **Open With**. Paste an image, a screenshot, or files copied in Finder with **⌘V**.

- Each movie or timed animation opens as a separate project. The app creates a silent editing copy and leaves the original in place.
- Still images of the same dimensions form a sequence in filename order, so frame 2 precedes frame 10. Clear **Combine selected stills into one sequence** in the import panel for separate projects.
- Choose or drop a folder to import its still images as one sequence. Each folder becomes a separate project. The app skips hidden files, links and subfolders. Import animations separately.
- Choose **Image sequence speed** in the import panel or in **Settings → Media**. The app remembers the speed for future imports, including files you paste or drop.
- Imported GIF, animated PNG, and animated WebP files use their frame delays. FFmpeg can open additional movie formats.
- If an import fails, review the affected items and retry them. Completed projects stay in the library.

## Edit

Click the filmstrip to seek. Drag across it or move the green handles to select a range. Press **⇧Space** to play that part and use the repeat button to loop it.

| Action | Key or control |
| --- | --- |
| Play or pause | Space |
| Step one frame or ten frames | ← / → or ⇧← / ⇧→ |
| Jump to the previous or next cut | ⌥← / ⌥→ |
| Set the selection start or end at the playhead | I / O |
| Go to a time or select a range | ⌘G / ⌘R |
| Select the current frame or extend its duration | ⇧⌘R / ⇧⌘H |
| Split at the playhead | ⌘B |
| Remove the selection or keep only the selection | Delete / ⌘T |
| Duplicate the selection | ⌘D |
| Undo or redo | ⌘Z / ⇧⌘Z |

**Go to Time** accepts seconds, a time like `1:02.5`, or a relative jump like `−5`. To select five seconds, press **⌘R**, set the start, and enter `+5` in **End**. **Hold Current Frame** adds time to that picture and the marks visible on it.

Press **Z** to zoom to a selection or return to the whole timeline. Use **⌘+**, **⌘−**, and **⌘0** to zoom in, zoom out, and fit. Drag the overview to move along the filmstrip without changing the selection. The **Fit** menu above the video controls preview magnification separately.

Click a clip above the filmstrip to select it. Drag the clip to an insertion marker to move it. **Move** also works across clip boundaries. **Speed** changes the selection. **Edit → Reset Edits** restores the source.

### Shorten pauses

Select a range and press **⇧⌘P**. The app looks for stretches of at least two seconds where the picture stays still. Adjust the minimum pause and how much to keep. Compare **Before** and **After** and uncheck anything you want to keep in full. Apply the changes with **Shorten Pauses**. One undo restores all the pauses.

### Crop in pixels

Click **Crop**. Drag on the preview to draw a box, drag inside to move it, or drag an edge or corner to resize it. Choose an aspect ratio or enter a width and height in source pixels. X and Y start at the top left. The arrow keys move the crop by one pixel, or ten with Shift.

Choose **Fit to Motion** to suggest a tighter crop around changes and markup across the edited timeline. The app searches inside the current box and respects a locked aspect ratio. Check the edges before you apply. Subtle movement and stationary details can fall outside the suggestion. Drag to adjust the box, or choose **Undo Fit** to restore the previous box.

**Center** aligns the box with the frame. **Reset Crop** selects the entire source. Press Return to apply or Escape to cancel.

## Markup

Press **⇧⌘A** or click **Markup**. Choose a tool below the video and set **Show during** to **Timeline** or **Selection**. Click to place a mark or drag to size it.

- Use **Cover** to hide pixels with a solid block. Check the first and last frames where the detail appears. If it moves, cover the whole path or use several timed covers.
- Use **Highlight** to outline an area. **Dim outside** darkens the rest of the picture. Details remain visible in the darkened area.
- Drag an **Arrow** from tail to tip. Use **Caption** for text or **Step** for numbered instructions.

To show a keyboard shortcut in a caption, click **⇧** and **⌘**, then type **E** to display **⇧⌘E**. **More** inserts the symbol for Return, Tab, Delete, Escape, or an arrow. The buttons insert symbols at the cursor or replace selected text. Press **⌥Return** for a new line or **Return** to save.

Select a mark on the video or in the list. **At playhead** shows only marks visible now. Drag the bar above the filmstrip to move a mark in time. Drag its ends to adjust the start and end. **Use selection** and **Entire timeline** replace the mark’s timing.

Drag marks to move them, or use the arrow keys to move by one pixel and Shift-arrow for ten. Hold a key for one continuous move. Use **⌘D** to duplicate, **Delete** to remove, and **Arrange mark** to change the stacking order. Click **Done** or press Escape to return to the export controls.

To reuse a mark, select it and press **⌘C** to copy or **⌘X** to cut. Choose a time range in this project or another one and press **⌘V**. The new mark lasts for the selected range. Its position scales with the source dimensions, so check the placement and timing of any covers. You can also paste a copied caption as plain text in another app.

## Preview and save

1. Set **Export range** to **Timeline** or **Selection**. The duration shown is for one GIF play. A selection export leaves the other clips editable.
2. Set the width and frame rate. **Original** keeps the picture at full resolution. Turn on **Background** to add padding, color, rounded corners, or a shadow. Choose a **Canvas** ratio such as **1:1** or **9:16** to fit the picture without cropping. **Automatic** follows the padded picture. Use **Fit to Size** to set a maximum width, height, or both. The preview shows the resulting dimensions, including any background. **Direction** can play forward, in reverse, or back and forth with **Bounce**.
3. Press **⌘P** for a GIF preview. Check the file size and frame count. Use Space to pause, arrows to step, and **100%** to see a GIF pixel at screen resolution. Preview speed does not affect the file.
4. Turn on **Compare** and drag the divider to compare compression with the edited frame. **Edit This Frame** returns to the matching picture in the editor.
5. Drag the GIF title into another app, open the Share menu, press **⌘C** to copy, or click **Save GIF**. **⌘E** in the editor exports a GIF directly.

Open the last saved GIF with the preview button next to **Last export** or **Selection**. Drag, Share, and Copy GIF use the exact animation you checked, even if the file moves while the preview is open. To copy the file itself, use the copy button next to the last export in the editor.

### Choose a format

| Output | When to use it |
| --- | --- |
| GIF | An animation for an app that accepts GIFs. The built-in encoder stores changes between frames. Select FFmpeg for manual palette and dithering controls. |
| Animated PNG | Lossless animation for sharp text and detailed colors. Uses the built-in encoder. |
| WebP | Lossless animation for viewers that support animated WebP. Select FFmpeg in **Settings → Media**. |
| MP4 | Silent video. Press **⇧⌘E**. Video dimensions round down to even pixels. |
| Current frame | Copy the picture as a PNG or press **⇧⌘S** to save it with the crop, visible marks, and background. |
| PNG sequence | Choose **File → Export PNG Sequence** to save numbered images in a new folder. It uses the export range, width, frame rate, direction, and background for one pass. Repeat, end pause, and size limit do not apply. Use the same image sequence speed on import to keep the timing. |

**Repeat**, **End pause**, and **Size limit** apply to animated images. Repeat counts extra plays. End pause extends the last picture on each play. Size limit retries at smaller widths. For a 500 kB limit, enter `0.5` MB. If the clip cannot fit, trim it or raise the limit. An existing destination stays intact on failure.

If FFmpeg stops during a GIF or MP4 export, choose **Retry with macOS** to use the built-in encoder once. This keeps the range and destination. The built-in encoder chooses GIF colors and dithering automatically. Your default encoder stays the same.

If a file changes while the app is exporting or the final save fails, choose **Save As** to keep the finished export in another location. In GIF Preview, choose **Save GIF** again. The app can reuse the finished file.

Choose **Presets → Save current settings** to reuse export settings. Choose a default under **Settings → Media → New projects**. Existing projects keep their settings. A preset leaves the crop, selection, and export range alone.

## Manage projects

Press **⌘F** to search names and captions. Right-click a project to rename it, pin it to the top, or show the source in Finder. Edits save in the library.

Open **Library options** beside the project count to sort by date, name, edited duration, or source size. Pinned projects stay first. Choose **Compact List** to see more at once. The app remembers both choices.

**Largest Source First** shows the size of each source movie and the total for the visible projects. Search to narrow the total. The free space below it is for the whole disk. Copies can share storage, and moving a project to Trash may leave the space in use.

When you switch projects or quit, screen2gif remembers your playhead, selection, timeline zoom, and export range on this Mac. Check **Export range** before sharing. A project copy opens at the start with the whole timeline selected. Undo and redo survive project switches until you quit.

| Goal | Command |
| --- | --- |
| Try a different edit | **File → Duplicate Project** (⇧⌘D) creates an independent copy. |
| Work on another Mac | **File → Save Project Copy** (⌘S) creates a `.screen2gif` package. Open it to import a new project. |
| Join edited recordings | **File → Combine Projects** uses each full timeline as one clip. Put the clips in order, choose the canvas and margins, and create a project. The originals stay editable. |
| Save several projects | **File → Export Projects** writes each full timeline with its own settings, or saves editable project copies. Choose a folder. **Retry Unfinished** skips completed items. |

**A project copy includes the full source**, including material you cut, cropped, or covered. Share the rendered export to show only the finished edit. Drag a saved export badge from the library to another app, or use the editor’s copy and Share controls. Export again after making changes.

## Recover your work

Use **Recover** in the toolbar if a recording was interrupted or a project could not open. Recovery can save a readable part of a recording as a new project. The last seconds may be missing. A very short recording may have no complete video yet.

If project settings are unreadable, choose **Restore Backup** when offered. Recent edits may be missing. If no backup opens, **Recover Movie** rebuilds the project from the full source recording. This removes all cuts, crops and covers from the timeline. Check the result and hide private details again before sharing. Copies of unreadable settings stay in the project folder.

The library lives in `~/Library/Application Support/screen2gif/Library`. **Settings → Media → Show Library in Finder** opens it. Moving a project to the Trash removes its library folder. Original imports and separately saved exports stay in place. Keep free disk space for recordings and temporary export files. The app does not capture audio or log keystrokes.

## Checks

- `./scripts/test.sh` runs the Swift Testing suites using Xcode or the standalone Command Line Tools.
- `swift run Checks` generates local media and exercises both encoders if FFmpeg is installed. Add `--built-in-only` for macOS media processing or `--software-only` for FFmpeg.
- `./scripts/check-editor.sh` uses a temporary library and a private pasteboard. It checks editing, project copies, recovery, preview, export, and cancellation.
- `swift run Studio --check-selection` checks the area picker in an offscreen panel.
- `swift run Studio --check-recording` needs a logged-in Mac with an awake display. It records only the test app’s own color window and verifies pause handling, output colors, and GIF export.
