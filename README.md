# Tessera — photo & video collage maker for iPhone

SwiftUI app for iOS 18+, in light and dark mode. No third-party dependencies.

## Run it on your iPhone

1. Copy `Signing.local.xcconfig.example` to `Signing.local.xcconfig` and put your Apple Developer
   Team ID in it. That file is git-ignored, so your Team ID never gets committed.
   (Don't pick the team in Xcode's Signing & Capabilities tab: Xcode would write the ID into the project file.)
2. Open `Tessera.xcodeproj` in Xcode. The bundle identifier is `com.algordeev.tessera`; if you build your own copy, change it to an ID you own.
3. Pick your iPhone as the run destination and press **Run**.

Video export is much faster on a real device than in the Simulator, because the Simulator has no hardware HEVC encoder.

## Features

- **Templates**: up to 20 layouts for each cell count from 1 to 12, built automatically from grids, strips and "feature cell" patterns.
- **Resizable borders**: on the Layout or Border tab, drag the white handles between cells.
- **Formats**: 1:1, 4:5, 9:16, 3:4, 2:3, 16:9, 4:3, 3:2, 1.91:1.
- **Border style**: inner spacing, outer padding, rounded corners, and the background/border colour.
- **Cell editing**: drag to move, pinch to zoom, and twist with two fingers to rotate media inside its frame. The cell toolbar has
  Replace, Fit/Fill, Rotate, Speed (videos), Mirror, Swap (tap another cell), Mute, Volume, Loop (repeat to fill the timeline), Reset and Remove.
- **Free rotation**: a ±90° fine-tune dial (1° steps, snaps at 0° and ±90° with a haptic tick) around the current quarter turn, plus −90°/+90°, Center,
  Fill (auto-zoom so no corners show) and Reset.
- **Speed**: 0.25×–4× for each clip (Timeline → select a clip → Speed) or for a whole video (cell toolbar → Speed). Changing speed shifts later
  clips so gaps stay the same. *Keep original pitch* keeps voices natural.
- **Timeline**: one track per video cell plus a music track. It has a fixed centre playhead: scroll to scrub, pinch to zoom.
  Tap a clip to select it, then drag the white handles to trim, drag the body to move it, or use **Split** (at the playhead) and **Delete**.
  The music track shows a waveform and has volume and fade in/out.
- **Music**: import any audio file from Files.
- **Bigger preview**: full-screen playback.
- **Undo / redo** for every edit.
- **Light and dark mode**: follows the iPhone setting until you tap the sun/moon button on the home screen,
  then remembers your choice. The full-screen preview always stays dark.
- **Saved projects**: every change autosaves. Projects appear under *My Projects* on the home screen;
  long-press a project to rename, duplicate or delete it.
- **Save to Photos**:
  - Photos-only collages save as HEIC, JPEG or PNG.
  - Collages with video or music save as HEVC `.mov`.
  - **Original** resolution is the size at which the most detailed cell shows its media pixel-for-pixel. Photos are capped at 6144 px on the long side; video is capped at 4K pixel count.
  - Media is imported with `preferredItemEncoding: .current`, so nothing is re-encoded on import.

## Code map

| Folder | What's inside |
| --- | --- |
| `Models/` | `LayoutNode` (split tree + template catalog), `CollageDocument`, `CollageGeometry` (shared math for preview and export) |
| `Editor/` | `EditorModel`: editing state, undo, autosave, import, clip operations |
| `Persistence/` | `ProjectStore`: saving, listing, renaming, duplicating, deleting projects; removes unused media |
| `Playback/` | `PlaybackEngine` (synced AVPlayers per cell), `CompositionBuilder` (AVComposition for preview and export) |
| `Render/` | `CollageRenderer` (Core Image), `CollageCompositor` (custom AVVideoCompositing), `Exporter` |
| `Views/` | Home, Editor, Canvas, Panels, Timeline, Preview, Export |
| `Debug/` | Debug-only demo content and an export self-test |

## Debug launch arguments (Debug builds only)

- `-demo`: opens the editor with generated test videos and a photo (no photo library needed).
- `-demo -timeline`: same, opening on the Timeline tab with a clip selected.
- `-featuretest`: checks speed, rotation, old-project loading and exports; report in `Documents/featuretest.txt`.
- `-demo -rotatepanel` / `-demo -speedpanel`: open the editor on the rotation or speed panel.
- `-persisttest`: saves the demo project, reloads it, and tests duplicate/rename/delete; report in `Documents/persisttest.txt`.
- `-selftest`: also renders a photo and a video export and writes a report to the app's `Documents/selftest.txt`.

## How projects are stored

- `Application Support/Projects/<id>/project.json` + `thumb.jpg` for each project.
- `Application Support/Media/`: imported originals shared by all projects. This folder is excluded from iCloud backup,
  because it holds copies of the user's own Photos/Files items. Media unused by any project is deleted at launch and after a project is deleted.
  If a file goes missing (for example after restoring a backup), that cell opens empty instead of failing.

## Not built yet

- Text, stickers, filters, transitions.
- Music from the Apple Music library (DRM); use files from the Files app instead.
