# Feature comparison

This is a working checklist against [Gifox 2.10 for Mac](https://gifox.app/) and its [user guide](https://gifox.app/docs/using-gifox). It counts workflows, not identical controls or the number of preferences. The comparison excludes licensing, billing, updates, analytics and support for older macOS releases. It includes cloud services. An implemented item means a user-facing code path exists. The checks below describe actual test coverage separately.

| Workflow | Implemented | Missing |
| --- | --- | --- |
| [Selection](https://gifox.app/docs/recording) | Draw an area, move it, resize it, enter dimensions, lock proportions, recall the last area, snap to a window, record a full display (8) | Convert a snapped window into a free area (1) |
| Recording | Pointer visibility, click highlights, window shadows, frame rate, Retina scaling, countdown, pause and resume, floating controls, menu bar stop (9) | Keyboard overlays, custom interaction styles, wallpaper behind a captured window, restart in place (4) |
| [Conversion](https://gifox.app/docs/converting) | Movie import, GIF import, image sequences, drag and drop, Open With (5) | Batch import as separate projects (1) |
| [Editing](https://gifox.app/docs/editing) | Preview and scrub, trim, split, delete a range, duplicate, reorder, crop, change speed, undo and redo (9) | Drag whole timeline clips to reorder (1) |
| [Export](https://gifox.app/docs/exporting) | Re-export, per-project settings, output dimensions, frame rate, palette size, dithering, repeat count, end pause (8) | — |
| Library and [shortcuts](https://gifox.app/docs/shortcuts) | Menu bar library access, posters, rename, reveal in Finder, move to Trash, global capture shortcuts (6) | Custom shortcut bindings (1) |
| [Sharing](https://gifox.app/docs/sharing) | Copy file, drag exported file to another app, macOS Share menu (3) | Native Dropbox, Google Drive and Imgur integrations (3) |

**48 of 59 items implemented (81%)** on this unweighted checklist. This is an estimate of implementation coverage. The two apps have different interfaces. For example, screen2gif uses a full editor window with a recent-projects menu, and reorders selections with Move. It does not claim complete compatibility with every source format, encoder or service.

## Verification

- The executable checks generate movies and images, verify edited frame colors and timing, inspect GIF metadata, check size optimization and render MP4. The independent live recording check passed with a 480 × 240 window owned by the test app. It checked red and blue frames on opposite sides of a pause and measured 1.8 seconds of recorded video.
- A local UI check imported a six-second test movie, reopened its project, selected 2.30 seconds by dragging, cut the selection and applied 2× speed. The saved project exported through the same renderer to a 960 × 540 GIF with 28 frames and a 1.87-second duration at 15 fps.
- Additional manual checks require screen recording permission. Select a known region on each display, record pointer clicks with highlights on and off, move a captured window, pause and resume, then check the exported file. Confirm that the floating controls are absent and that the source is still editable after reopening.
