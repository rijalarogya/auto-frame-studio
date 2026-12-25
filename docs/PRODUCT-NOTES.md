# Auto Frame Studio product notes

## What ships in v0.15.0

Record Mac tutorials in vertical (9:16) or horizontal (16:9) video. For Window and Entire screen takes, you can also export in 1:1, 4:3 or 4:5. Choose what viewers see, record a take, then refine camera placement, source crop, balanced split framing, macOS-style wallpapers, click zooms, cuts, audio and local subtitles in the same app. Recordings stay on the Mac. No account is required.

The community build runs on Apple silicon (M1 or newer) with macOS 15 or later. It is ad-hoc signed and has no Apple notarization. See the [installation guide](../README.md#install-on-your-mac) for first launch and permissions.

### Frame a demo

| Source | What viewers see | What to check before recording |
| --- | --- | --- |
| Auto Frame | The area inside a green guide, sized for the space available in the video | Move the guide over the demo. Keep notifications and unrelated windows outside it. |
| Window | One chosen app window | Click **Choose window** when ready. Switching tabs never auto-triggers the sharing picker. |
| Entire screen | Everything on the chosen display | Click **Choose display** when ready. Clear private content and use **● REC** in the menu bar or grant Screen Recording Access for automatic clean capture. |

For a phone tutorial, start with 60% screen and 40% camera in **Auto Frame**. The camera sits below the demo in vertical video or beside it in horizontal video. Drag the divider to change the split. Choosing a display in **Auto Frame** hides setup and opens a floating preview. Drag **Move frame**, use the target to recenter, or choose **Largest**. The guide stays put when the browser moves. Click **Record** to begin or **×** to return to setup. The guide stays out of the video.

With **Window** or **Entire screen**, choose **Split** for matched-height dual cards over a studio backdrop (carrying your setup split ratio straight into the editor) or **Circle** for a freely movable camera overlay (15% to 55%).

### Record a take

- Share a source with the macOS picker when you click **Choose window** or **Choose display**. Manage ongoing screen access under **Recording → Screen Recording Access** (or directly from the standby card). Camera and microphone permissions are separate.
- Select a camera and microphone independently. Enable system audio to capture sound from the Mac. Set a countdown if needed — the floating camera preview stays visible during countdown and clears before frame 1 on clean single-display captures.
- Show the pointer, highlight clicks or zoom on click. Preview the zoom strength before recording. Click effects store click positions and times. Click zoom also saves up to 1.6 seconds of pointer movement after a click.
- Pause, resume or stop from the recording controls. For a shared display, use **● REC** in the menu bar, click the Dock icon to bring controls back, or enable **Record floating controls** when needed.

### Edit and export

| Task | How it works |
| --- | --- |
| Position & style camera | Open **Camera** to drag a floating overlay directly in the preview (no forced snapping), pick from 9 quick **Position** anchors, nudge with **Arrow keys**, choose **Square / Rounded / Circle** edges, switch **Floating / Split / Split Flip**, set **When zoomed** behavior, or expand **Style** for borders and drop shadows. |
| Crop & reframe camera | Click **Crop camera…** to crop your webcam visually with handles, pan and aspect locks (`Free`, `1:1`, `4:3`, `16:9`, `3:4`, `9:16`), toggle **Mirror image**, or expand **Reframing** to zoom and pan. Split the timeline to customize **This clip** separately from **All clips**. |
| Style backgrounds & aspect | On Window and Entire screen takes, open **Composition** to choose **Image** (11 built-in procedural wallpapers + local image selection + blur), **Hidden** (edge-to-edge with zero frame chrome), **Gradient** (12 studio presets + custom stops/angle) or **Color** (18 swatches + custom picker), tune **Padding / Corners / Shadow**, and switch between **Original**, **16:9**, **9:16**, **1:1**, **4:3** and **4:5**. Auto Frame takes hide Composition so your green-box framing stays intact. |
| Cut a mistake | Keep screen and camera linked. Split at both ends, select the middle clip and press **Delete**. Undo restores the cut. |
| Hide the camera briefly | Unlink the tracks, select the camera segment and choose **Hide**. The screen fills the gap. Keep or mute the voice, then use **Restore** if needed. |
| Refine zooms | Open **Zoom** to toggle **Apply zooms** globally without deleting segments, add a zoom at the playhead, adjust strength and easing, or switch each block between **Follow cursor** and **Fixed** focus. |
| Mix audio | Adjust the microphone and system volume separately, mute either track or reduce system sound by 65%. |
| Caption speech | Type cues or import SRT on any supported Mac. Local US English transcription requires macOS 26 or later, microphone audio and Apple speech files. Filler removal changes caption text only. |
| Style captions | Edit wording and timing. Generated and imported captions show up to four words at once. Adjust size, height, color, opacity, word highlighting and the background pill. |
| Deliver a video | Export MP4 or MOV at 720p or 1080p, 30 or 60 fps (following your active Composition aspect ratio). Choose quality, burn captions into the picture or save a separate SRT file. |

**Editor shortcuts** — **Space** plays or pauses, **⌘B** splits, **⌘L** toggles linking, **Delete / Forward Delete** removes the selected clip, zoom or subtitle cue, **Arrow keys** nudge a selected floating camera (**Shift** for larger steps, **Option** for 1 px, **Esc** to deselect), **⌘Z** undoes and **⇧⌘Z** redoes. **⇧⌘F** opens full-screen preview (**Esc** exits).

Reopen a take from **Recordings** to edit it again. Moving a take to Trash includes its original clips and exports stored inside it. Keep a separate copy of the finished video.

## What changed in v0.15.0

- **Camera studio controls.** Freely drag floating cameras directly in the preview (zero forced snapping), nudge immediately after dragging with arrow keys, switch between **Floating**, **Split** and **Split Flip**, choose **When zoomed** transitions, pick **Square / Rounded / Circle** edges in both Floating and Split modes, crop your camera visually with **Crop camera…**, and apply per-clip overrides with smooth transitions.
- **Composition backgrounds and responsive aspect ratios.** Added **Image** (11 built-in procedural macOS-style wallpapers led by Sonoma Meadow, plus local image selection and blur), **Hidden**, **Gradient** (12 luminous presets + customizer) and **Color** (18 studio swatches), **Padding / Corners / Shadow** frame sliders, and **Original / 16:9 / 9:16 / 1:1 / 4:3 / 4:5** aspect presets with matched-height horizontal splits and uncropped vertical splits.
- **Auto Frame preservation.** Auto Frame recordings keep their exact pre-framed split workflow (hiding Composition and floating switchers while keeping Camera crop, mirror, zoom and pan).
- **Zoom controls & setup polish.** Added global **Apply zooms** and **Follow cursor / Fixed** controls in the Zoom tab; switching to **Window** or **Entire screen** in setup no longer auto-triggers the macOS sharing picker; fixed circle camera scaling artifacts and restored Entire screen floating/countdown camera HUD options; made collapsible inspector sections clickable across the full header row.
