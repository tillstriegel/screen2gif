# Feature comparison

This is a working checklist against [Gifox 2.10 for Mac](https://gifox.app/) and its [user guide](https://gifox.app/docs/using-gifox). It counts workflows, not identical controls or the number of preferences. The comparison excludes licensing, billing, updates, analytics and support for older macOS releases. It includes cloud services. An implemented item means a user-facing code path exists. The checks below describe actual test coverage separately.

| Workflow | Implemented | Missing |
| --- | --- | --- |
| [Selection](https://gifox.app/docs/recording) | Draw an area, move it, resize it, enter dimensions, lock proportions, recall the last area, snap to a window, record a full display, convert a snapped window into a free area (9) | — |
| Recording | Pointer visibility, click highlights, window shadows, frame rate, Retina scaling, countdown, pause and resume, floating controls, menu bar stop, restart in place (10) | Keyboard overlays, custom interaction styles, wallpaper behind a captured window (3) |
| [Conversion](https://gifox.app/docs/converting) | Movie import, GIF import, image sequences, drag and drop, Open With, batch import as separate projects (6) | — |
| [Editing](https://gifox.app/docs/editing) | Preview and scrub, trim, split, delete a range, duplicate, move a selection, drag clips to reorder, crop, change speed, undo and redo (10) | — |
| [Export](https://gifox.app/docs/exporting) | Re-export, per-project settings, output dimensions, frame rate, palette size, dithering, repeat count, end pause (8) | — |
| Library and [shortcuts](https://gifox.app/docs/shortcuts) | Menu bar library access, posters, rename, reveal in Finder, move to Trash, global capture shortcuts (6) | Custom shortcut bindings (1) |
| [Sharing](https://gifox.app/docs/sharing) | Copy file, drag exported file to another app, macOS Share menu (3) | Native Dropbox, Google Drive and Imgur integrations (3) |

**52 of 59 items implemented (88%)** on this unweighted checklist. This is an estimate of implementation coverage. The two apps have different interfaces. In screen2gif, drag clips in the row above the filmstrip or use Move on any selected range. GIF palette size and dithering controls require FFmpeg. It does not claim complete compatibility with every source format, encoder or service.

## Verification

- The [media checks](docs/guide.md#checks) generate their own inputs. They verify frame colors and timing after cuts and speed changes, orientation, GIF metadata, size limits, silent MP4 output, and cancellation. The live recording check captures a 480 × 240 test window and verifies red and blue frames on opposite sides of a pause in both the movie and the exported GIF.
- The editor check uses an isolated library. It exercises clip dragging, crop adjustment, selection playback, undo and redo, preset persistence, and project reload. It compares the GIF preview bytes with the clipboard and the saved file.
- Additional manual checks require screen recording permission. Select a known region on each display, record pointer clicks with highlights on and off, move a captured window, pause and resume, then check the exported file. Confirm that the floating controls are absent and that the source is still editable after reopening.
