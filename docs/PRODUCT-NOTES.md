# Auto Frame Studio product notes

## What ships in v0.14.1

Auto Frame Studio records Mac tutorials in vertical (9:16) or horizontal (16:9) video. Choose what viewers see, record a take, then fix cuts, camera framing, sound and captions in the same app. Recordings stay on the Mac. No account is required.

The community build runs on Apple silicon (M1 or newer) with macOS 15 or later. It is ad-hoc signed and has no Apple notarization. See the [installation guide](../README.md#install-on-your-mac) for first launch and permissions.

### Frame a demo

| Source | What viewers see | What to check before recording |
| --- | --- | --- |
| Auto Frame | The area inside a green guide, sized for the space available in the video | Move the guide over the demo. Keep notifications and unrelated windows outside it. |
| Window | One chosen app window | Check that the whole page is readable. A wide window may leave room above and below in a vertical video. |
| Entire screen | Everything on the chosen display | Clear private content and use the menu bar recording controls. |

For a phone tutorial, start with 60% screen and 40% camera. The camera sits below the demo in vertical video or beside it in horizontal video. Drag the divider to change the split. Choosing a display in **Auto Frame** hides setup and opens a floating preview. Drag **Move frame**, use the target to recenter, or choose **Largest**. The guide stays put when the browser moves. Click **Record** to begin or **×** to return to setup. The guide stays out of the video.

With **Window** or **Entire screen**, choose **Split** for separate panels or **Circle** for a movable camera overlay. Drag the circle to a clear spot and set its size from 15% to 55%. The circle stays put when the screen zooms.

### Record a take

- Share a source with the macOS picker. Manage ongoing screen access under **Recording → Screen Recording Access**. Camera and microphone permissions are separate.
- Select a camera and microphone independently. Enable system audio to capture sound from the Mac. Set a countdown if needed.
- Show the pointer, highlight clicks or zoom on click. Preview the zoom strength before recording. Click effects store click positions and times. Click zoom also saves up to 1.6 seconds of pointer movement after a click.
- Pause, resume or stop from the recording controls. For a shared display, use **● REC** in the menu bar. Bringing floating controls onto the shared display can put them in the video.

### Edit and export

| Task | How it works |
| --- | --- |
| Cut a mistake | Keep screen and camera linked. Split at both ends, select the middle clip and press **Delete**. Undo restores the cut. |
| Hide the camera briefly | Unlink the tracks, select the camera segment and choose **Hide**. The screen fills the gap. Keep or mute the voice, then use **Restore** if needed. |
| Reframe the camera | In **Layout**, mirror, scale or reposition the image. Circle recordings also have size and horizontal and vertical position controls. |
| Refine a zoom | Select a zoom or add one at the playhead. Adjust strength, easing and pointer following, or remove the zoom. |
| Mix audio | Adjust the microphone and system volume separately, mute either track or reduce system sound by 65%. |
| Caption speech | Type cues or import SRT on any supported Mac. Local US English transcription requires macOS 26 or later, microphone audio and Apple speech files. Filler removal changes caption text only. |
| Style captions | Edit wording and timing. Generated and imported captions show up to four words at once. Adjust size, height, color, opacity, word highlighting and the background pill. |
| Deliver a video | Export MP4 or MOV at 720p or 1080p, 30 or 60 fps. Choose quality, burn captions into the picture or save a separate SRT file. |

**Editor shortcuts** — Space plays or pauses, ⌘B splits, ⌘L toggles linking, ⌘Z undoes and ⇧⌘Z redoes. ⇧⌘F opens full-screen preview. Escape returns to the editor.

Reopen a take from **Recordings** to edit it again. Moving a take to Trash includes its original clips and exports stored inside it. Keep a separate copy of the finished video.

## What changed in v0.14.1

- **Delete a selection.** Click a linked clip, zoom block or subtitle cue in the timeline, then press Delete or Forward Delete. The last clip is protected. In a text field, Delete edits the text.
- **Move the camera.** The circle follows the drag in setup and saves its position when you let go. In the editor, camera sliders reuse the loaded video tracks.
- **Place subtitles.** Drag **Vertical position** to see captions move over the video. Release to save the new height. This keeps the player loaded while you adjust the text.
