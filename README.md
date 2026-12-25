# Auto Frame Studio

**Auto Frame draws a green box on your Mac so you can see exactly what will fit in your video.** Put a website inside the box, add your camera beside or below it, and record a tutorial that’s easy to follow on a phone or desktop.

Auto Frame Studio is a free, lightweight, open-source Mac app. Record your screen and camera, drag or crop your camera overlay, choose a wallpaper and aspect ratio, zoom in on clicks, cut mistakes and burn in local subtitles. Your recordings stay on your Mac. You don’t need an account.

**[Download Auto Frame Studio for Mac · 0.15.0 · about 4.0 MB](https://github.com/rijalarogya/auto-frame-studio/releases/download/v0.15.0/Auto-Frame-Studio-0.15.0-arm64.dmg)**

Apple silicon (M1 or newer) · macOS 15 or later · [First launch help](#install-on-your-mac) · [Product notes and shortcuts](docs/PRODUCT-NOTES.md) · [All releases](https://github.com/rijalarogya/auto-frame-studio/releases)

Apple hasn’t verified this community build. You may see a warning the first time you open it. [See what’s new in 0.15.0](https://github.com/rijalarogya/auto-frame-studio/releases/tag/v0.15.0).

![Auto Frame Studio editor showing a balanced split recording over a Sonoma Meadow wallpaper with Camera layout, zoomed behavior, camera size and edge controls](docs/images/editor.jpg)

## How Auto Frame works

A whole desktop can be hard to read on a phone. With Auto Frame, you choose how much room your face needs. The green box changes shape to fit the space left for your screen.

![Green outline on a Mac desktop with a small preview, frame size controls and Record button on the right](docs/images/guide.jpg)

1. Choose **Vertical** for a phone video (9:16) or **Horizontal** for a wide video (16:9). Turn on **Camera** if you want to appear in the video.
2. Drag the white divider in the preview. Try **60% screen** and **40% camera**. Your camera goes below the screen in a vertical video or to its right in a wide one.
3. Click **Auto Frame** and choose a display if asked. The setup window moves out of the way so you can see the green box on your desktop.
4. Drag **Move frame** on the floating panel to place the box. Click the target icon to center it again. Choose **Largest** for more room.
5. Resize your browser to fit inside the box. Check that the buttons you’ll click are inside, then click **Record**.

<img src="docs/images/auto-frame-controls.jpg" width="280" alt="Floating Auto Frame panel with Move frame, the center button, a 9:16 preview, Zoom on click and Record">

**Need to get back to setup?** Click **×** in the top right of the floating Auto Frame panel. You may need to choose your display again.

The green line stays out of your video. The box stays in place even if you move your browser. Anything that appears inside it, including a notification, can show up in the recording. Auto Frame takes keep their exact pre-framed split layout in the editor while letting you crop, mirror, zoom or pan your camera.

## Install on your Mac

1. Open the downloaded **.dmg** file. Drag **Auto Frame Studio** into **Applications**.
2. Open the app from **Applications**. This community build is ad-hoc signed. It has no Apple Developer ID or Apple notarization.
3. If your Mac says it can’t verify the developer, check that you got the file from this project. If you trust it, go to **System Settings → Privacy & Security**, click **Open Anyway**, then confirm. A work or school Mac may block this step. If macOS reports damage or malware, stop. [Read Apple’s safety guide](https://support.apple.com/en-us/102445).
4. Click **Allow** when your Mac asks about the camera and microphone. You can turn either one off in the app if you don’t need it.
5. Select **Window** or **Entire screen**, then click **Choose window** or **Choose display** to open the macOS sharing picker. To manage ongoing access, open **Recording → Screen Recording Access** in the menu bar. If your Mac asks you to reopen the app, quit and open it from Applications.

**Already clicked Don’t Allow?** Open **System Settings → Privacy & Security**. Check **Camera**, **Microphone** and **Screen & System Audio Recording** separately. Turn on Auto Frame Studio for the features you want. Sharing through the picker works without ongoing screen access.

## Choose what to record

| Choose | When to use it |
| --- | --- |
| **Auto Frame** | Show a close view of part of your screen, sized to fit your video before you hit Record. |
| **Window** | Show one app window. Pick it with **Choose window**. |
| **Entire screen** | Switch between apps during a demo. Pick a display with **Choose display**. |

### Circle or Split?

When you record a **Window** or the **Entire screen**, turn on **Camera** to choose **Circle** or **Split** before recording — and switch freely between **Floating**, **Split** and **Split Flip** afterward in the editor.

| Circle | Split |
| --- | --- |
| ![A 28% camera circle at the bottom right of a vertical SortLens demo](docs/images/window-circle.png) | ![The same SortLens window above the camera in a 60% screen and 40% camera split](docs/images/window-split.png) |
| Drag your face out of the way of a button. Adjust **Circle size** from 15% to 55%. | Give your camera its own balanced card. Adjust the split ratio in setup or after recording. |

**Want viewers to read a small part of the page?** Choose [Auto Frame](#how-auto-frame-works) and fit that part inside the green box.

### Choose what people hear

Turn on **Microphone** for your voice and **System audio** for sounds from your Mac. You can turn off the camera and still narrate, or keep the camera on and mute the mic. Set a countdown and click **Start recording**.

Drag the camera thumbnail to move the pause and stop buttons. When you share a whole display, look for **● REC** in the menu bar so controls stay out of your video, or click the Dock icon to bring them back. You can also turn on **Record floating controls** or grant Screen Recording Access for automatic clean capture.

## Frame, drag and crop your camera

Open the **Camera** tab in the editor to adjust your camera without recording again:

![Floating circular camera over a Sonoma Meadow wallpaper with size, 9-point quick position anchors, edge shape, crop and mirror controls](docs/images/camera-floating.jpg)

- **Drag freely in the preview:** Place a floating camera anywhere with no forced snapping, tap one of the 9 **Position** anchors, or nudge with **Arrow keys** (hold **Shift** for larger steps, **Option** for 1 px precision, **Esc** to deselect).
- **Layout and When zoomed:** Switch between **Floating**, **Split** and **Split Flip** on Window and Entire screen recordings, and choose how the camera reacts **When zoomed** (stay floating, switch to split, hide, shrink, avoid the zoom focus or move to a custom zoomed spot).
- **Edges and Style:** Pick **Square**, **Rounded** or **Circle** edges in both Floating and Split modes, then open **Style** for custom borders and drop shadows.
- **Visual source crop and reframing:** Click **Crop camera…** to crop your webcam feed visually with aspect locks (`Free`, `1:1`, `4:3`, `16:9`, `3:4`, `9:16`), toggle **Mirror image**, or open **Reframing** to zoom and pan.
- **Per-clip camera overrides:** Split the timeline and choose **This clip** to customize camera placement or style for a single segment with smooth transitions across cuts.

## Backgrounds and aspect ratios

For **Window** and **Entire screen** takes, open **Composition** to style the frame and repurpose a recording across platforms:

![Composition tab showing 11 built-in macOS-style wallpapers, custom image selection, padding, corners, shadow and aspect ratio presets](docs/images/composition.jpg)

- **Backgrounds:** Pick from **11 built-in procedural wallpapers** (starting with Sonoma Meadow), choose a **Custom** image from your Mac with adjustable **Blur**, choose from **12 gradients** (with customizable stops and angle) or **18 solid studio colors**, or pick **Hidden** for an edge-to-edge frame with zero chrome.
- **Frame controls:** Tune **Padding**, **Corners** and **Shadow** over any visible background.
- **Aspect ratios:** Switch cleanly between **Original**, **16:9**, **9:16**, **1:1**, **4:3** and **4:5**. Horizontal and square splits keep equal-height screen and camera cards side by side; vertical splits stack your uncropped screen cleanly with your camera.

## Help viewers follow your clicks

- **Show pointer** lets people see your cursor. **Highlight clicks** adds a short glow where you click.
- **Zoom on click** brings a small button or menu closer. Try **1.6×** and press the play button beside the slider in setup to preview it.
- In the **Zoom** tab, toggle **Apply zooms** to turn all zoom animations on or off without deleting your segments. Select any zoom block to adjust strength, easing, or switch between **Follow cursor** and **Fixed** focus. Pause anywhere and choose **Add zoom at playhead** to insert a zoom manually.

Click effects save the time and place of clicks inside the recorded area. Click zoom also saves up to 1.6 seconds of pointer movement after each click.

## Cut a mistake or hide the camera

The blue row is your screen. The green row is your camera. Keep them **Linked** to cut both together. Pause just before a mistake, click **Split** (**⌘B**), then split again at the end of the mistake. Select the middle piece and press **Delete** or click the trash button.

You can also click a zoom or subtitle block on the timeline and press **Delete** or **Forward Delete**. When you’re typing a caption, Delete edits the text. Press **⌘Z** to undo and **⇧⌘Z** to redo.

To hide your face for part of the video, turn off **Linked** (**⌘L**), select the camera clip and choose **Hide**. The screen fills the space. Use the speaker button to keep your voice or mute it. Choose **Restore** to bring the picture back. Open **Audio** to adjust microphone and system sound, or click the expand arrows beside Play (**⇧⌘F**) for full-screen preview (**Esc** to exit).

## Add subtitles

1. Open **Subtitles → Transcript**. On macOS 26 or later, click **Generate local subtitles** to turn your microphone recording into English captions. Your Mac may need to download Apple’s US English speech files first. Your audio stays on your Mac.
2. Check the words and their timing. **Remove filler words** skips words like “um” in the text. It leaves your voice alone. Generated and imported subtitles show up to four words at a time.
3. Open **Style** to change the size, color and position. Drag **Vertical position** to preview the height and release to save it. Highlight each word as you say it. Turn on **Background pill** to put a rounded box behind the words so they’re easy to read.

![Subtitles tab showing four-word captions with green spoken-word highlighting over a split recording and style controls on the right](docs/images/subtitles.jpg)

Click a color to pick one from the screen, paste a color code or save a favorite. You can also type captions yourself or use **Import SRT** on any supported Mac. An SRT file is a text file with subtitles and the time each line appears.

## Save your video

Click **Export**. Export dimensions follow your active **Composition** aspect ratio. For a first video, try **MP4**, **1080p**, **High** and **30 fps**. You can also choose MOV, a smaller 720p video or 60 frames per second.

- **Burn in subtitles** makes the words a permanent part of the picture.
- **Save separate .srt file** gives you captions you can upload alongside the video.

![Export window with MP4, 1080p, High, 30 fps and both subtitle options](docs/images/export.jpg)

Open **Recordings** to edit a take again. Moving a take to the Trash also moves its original clips and any exports kept inside it. Save a copy of the finished video elsewhere first.

## Build from source

The [MIT license](LICENSE) lets you use, change and share the code. The app uses Swift and Apple’s built-in tools. It has no third-party package dependencies.

On an Apple silicon Mac with Xcode 26 and the macOS 26 SDK, run these commands in the project folder.

```sh
swift test
AFS_SIGN_IDENTITY=- ./scripts/build-app.sh
open "build/Auto Frame Studio.app"
```

See the [release checklist](docs/RELEASE.md) to build the DMG or check the files before publishing. [Report a problem](https://github.com/rijalarogya/auto-frame-studio/issues) with your macOS version and steps to repeat it. Leave out private recordings and account details.
