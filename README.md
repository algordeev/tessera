# Tessera — photo & video collage maker for iPhone

SwiftUI app for iOS 18+. No third-party dependencies.

## Run it on your iPhone

1. Copy `Signing.local.xcconfig.example` to `Signing.local.xcconfig` and put your Apple Developer
   Team ID in it. That file is git-ignored, so your Team ID never gets committed.
   (Don't pick the team in Xcode's Signing & Capabilities tab: Xcode would write the ID into the project file.)
2. Open `Tessera.xcodeproj` in Xcode and change the bundle identifier `com.yourname.tessera` to something unique.
3. Pick your iPhone as the run destination and press **Run**.

Video export is much faster on a real device than in the Simulator, because the Simulator has no hardware HEVC encoder.

## Features

- **Templates**: up to 20 layouts for each cell count from 1 to 12, built automatically from grids, strips and "feature cell" patterns.
- **Resizable borders**: on the Layout or Border tab, drag the white handles between cells.
- **Formats**: 1:1, 4:5, 9:16, 3:4, 2:3, 16:9, 4:3, 3:2, 1.91:1.
- **Border style**: inner spacing, outer padding, rounded corners, and the background/border colour.
- **Cell editing**: drag to move and pinch to zoom media inside its frame. The cell toolbar has Replace, Fit/Fill, Rotate, Mirror,
  Swap (tap another cell), Mute, Volume, Loop (repeat to fill the timeline), Reset and Remove.
- **Timeline**: one track per video cell plus a music track. It has a fixed centre playhead: scroll to scrub, pinch to zoom.
  Tap a clip to select it, then drag the white handles to trim, drag the body to move it, or use **Split** (at the playhead) and **Delete**.
  The music track shows a waveform and has volume and fade in/out.
- **Music**: import any audio file from Files.
- **Bigger preview**: full-screen playback.
- **Undo / redo** for every edit.
- **Save to Photos**:
  - Photos-only collages save as HEIC, JPEG or PNG.
  - Collages with video or music save as HEVC `.mov`.
  - **Original** resolution is the size at which the most detailed cell shows its media pixel-for-pixel. Photos are capped at 6144 px on the long side; video is capped at 4K pixel count.
  - Media is imported with `preferredItemEncoding: .current`, so nothing is re-encoded on import.

## Code map

| Folder | What's inside |
| --- | --- |
| `Models/` | `LayoutNode` (split tree + template catalog), `CollageDocument`, `CollageGeometry` (shared math for preview and export) |
| `Editor/` | `EditorModel`: editing state, undo, import, clip operations |
| `Playback/` | `PlaybackEngine` (synced AVPlayers per cell), `CompositionBuilder` (AVComposition for preview and export) |
| `Render/` | `CollageRenderer` (Core Image), `CollageCompositor` (custom AVVideoCompositing), `Exporter` |
| `Views/` | Home, Editor, Canvas, Panels, Timeline, Preview, Export |
| `Debug/` | Debug-only demo content and an export self-test |

## Debug launch arguments (Debug builds only)

- `-demo`: opens the editor with generated test videos and a photo (no photo library needed).
- `-demo -timeline`: same, opening on the Timeline tab with a clip selected.
- `-selftest`: also renders a photo and a video export and writes a report to the app's `Documents/selftest.txt`.

## Not built yet

- Saved projects / drafts (imported media lives in the temp folder while you edit).
- Text, stickers, filters, speed control, transitions.
- Music from the Apple Music library (DRM); use files from the Files app instead.
