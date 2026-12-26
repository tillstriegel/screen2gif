# Feature comparison

This project tracks 59 workflows from its original comparison with [Gifox 2.10 for Mac](https://gifox.app/) and its [user guide](https://gifox.app/docs/using-gifox). The checklist includes cloud services and excludes licensing, billing, updates, analytics, and support for older macOS releases. Each item counts once. An implemented item means the workflow is available in screen2gif.

| Workflow | Implemented | Missing |
| --- | --- | --- |
| [Selection](https://gifox.app/docs/recording) | Draw an area, move it, resize it, enter dimensions, lock proportions, recall the last area, snap to a window, record a full display, convert a snapped window into a free area (9) | — |
| Recording | Pointer visibility, click highlights, window shadows, frame rate, Retina scaling, countdown, pause and resume, floating controls, menu bar stop, restart in place (10) | Keyboard overlays, custom interaction styles, wallpaper behind a captured window (3) |
| [Conversion](https://gifox.app/docs/converting) | Movie import, GIF import, image sequences, drag and drop, Open With, batch import as separate projects (6) | — |
| [Editing](https://gifox.app/docs/editing) | Preview and scrub, trim, split, delete a range, duplicate, move a selection, drag clips to reorder, crop, change speed, undo and redo (10) | — |
| [Export](https://gifox.app/docs/exporting) | Re-export, per-project settings, output dimensions, frame rate, palette size, dithering, repeat count, end pause (8) | — |
| Library and [shortcuts](https://gifox.app/docs/shortcuts) | Menu bar library access, posters, rename, reveal in Finder, move to Trash, global capture shortcuts, custom recording shortcuts (7) | — |
| [Sharing](https://gifox.app/docs/sharing) | Copy file, drag exported file to another app, macOS Share menu (3) | Native Dropbox, Google Drive and Imgur integrations (3) |

**53 of 59 items implemented (90%)** on this checklist. The number measures coverage of these workflows only. Manual GIF palette size and dithering controls require FFmpeg. The optional export background adds a solid color or gradient. It does not capture desktop wallpaper behind a window.

## More in screen2gif

- [Record](docs/guide.md#record) in a pinned area, split a take into clips, or stop and copy a GIF with your default preset.
- [Edit](docs/guide.md#edit) a selection by time or frame, hold a picture, or review and shorten pauses.
- [Add timed marks](docs/guide.md#markup) with covers, highlights, arrows, captions, and numbered steps.
- [Check compression](docs/guide.md#preview-and-save) against the edited frame. Export GIF, animated PNG, WebP with FFmpeg, silent MP4, a single PNG or a numbered PNG sequence.
- [Manage projects](docs/guide.md#manage-projects) with search, pins, editable copies, combined timelines, and batch export.
- [Recover](docs/guide.md#recover-your-work) a readable part of an interrupted recording or restore a backup of project settings.

## Verification

- The [media checks](docs/guide.md#checks) generate their own inputs. They verify frame colors and timing after cuts and speed changes, orientation, GIF metadata, size limits, silent MP4 output, and cancellation. The live recording check captures a 480 × 240 test window and verifies red and blue frames on opposite sides of a pause in both the movie and the exported GIF.
- The editor check uses an isolated library and a private pasteboard. It exercises clip dragging, crop adjustment, timed marks, selection playback, undo and redo, preset persistence, project copies, batch export, and recovery. It compares the GIF preview bytes with the clipboard and the saved file.
- Additional manual checks require screen recording permission. Select a known region on each display, record pointer clicks with highlights on and off, move a captured window, pause and resume, then check the exported file. Confirm that the floating controls are absent and that the source is still editable after reopening.
