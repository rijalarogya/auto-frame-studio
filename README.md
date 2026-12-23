# Auto Frame Studio

A free, lightweight screen recorder and video editor for Mac. Record your screen and camera together, zoom in on clicks, and add subtitles. Your recordings stay on your Mac. You don’t need an account.

**[Download Auto Frame Studio for Mac · 0.13.2 · about 3 MB](https://github.com/rijalarogya/auto-frame-studio/releases/download/v0.13.2/Auto-Frame-Studio-0.13.2-arm64.dmg)**

Apple silicon (M1 or newer) · macOS 15 or later · [First launch help](#install-on-your-mac) · [All releases](https://github.com/rijalarogya/auto-frame-studio/releases)

Apple hasn’t verified this community build. You may see a warning the first time you open it.

## How Auto Frame works

Say you want to show a website in a video for phones. If you squeeze your whole desktop into the top half of the video, the text can be tiny. **Auto Frame draws a green box on your desktop** so you can see exactly where to put the website.

1. Choose **Vertical** for a tall video (9:16). Turn on **Camera**.
2. Drag the white line in the preview. Try **60% screen** at the top and **40% camera** at the bottom.
3. Choose **Auto Frame** and pick your display if asked. The green box matches the shape of the screen part of your video. The frame starts in the center. Drag **Move frame** on the floating panel to reposition it. Click the target icon to center it again. Choose **Largest** if you want more room and don’t mind the frame moving to one side.
4. Move your browser into the box and resize it to fit. Check that the buttons you’ll click are inside. Click **Record**.

![Green outline on a Mac desktop with a small preview, frame size controls and Record button on the right](docs/images/guide.jpg)

The green line stays out of the video. Anything that appears **inside** it can show up, even a notification. The box stays in place if you move your browser away.

Want more room for the website? Move the divider before you record. The box changes shape to match, so you won’t have to crop the edges later. Choose **Horizontal** for a wide video (16:9) with your camera on the right. Turn the camera off to give the screen the whole video.

![Vertical setup with the screen above the camera, a 60/40 divider and Zoom on click set to 1.6×](docs/images/setup.jpg)

## Install on your Mac

1. Open the downloaded **.dmg** file. Drag **Auto Frame Studio** into **Applications**.
2. Open the app from **Applications**. This build has no Apple Developer ID and hasn’t been notarized by Apple.
3. If your Mac says it can’t verify the developer, check that you got the file from this project. If you trust it, go to **System Settings → Privacy & Security**, click **Open Anyway**, then confirm. A work or school Mac may block this step. If macOS reports damage or malware, stop. [Read Apple’s safety guide](https://support.apple.com/en-us/102445).
4. Click **Allow** when your Mac asks about the camera and microphone. You can turn either one off in the app if you don’t need it.
5. Click **Choose display** or **Choose window** to share just that source. For ongoing access, click **Allow screen recording** instead. If your Mac asks you to reopen the app, quit and open it from Applications.

**Already clicked Don’t Allow?** Open **System Settings → Privacy & Security**. Check **Camera**, **Microphone** and **Screen & System Audio Recording** separately. Turn on Auto Frame Studio for the features you want. Sharing through the picker works without ongoing screen access.

## Choose what to record

| Choose | When to use it |
| --- | --- |
| **Auto Frame** | Show a close view of part of your screen, sized to fit your video. |
| **Window** | Show one app window. Pick it with **Choose window**. |
| **Entire screen** | Switch between apps during a demo. Pick a display with **Choose display**. |

A whole screen or window may leave space around the picture to keep all four edges in view.

Turn on **Microphone** for your voice and **System audio** for sounds from your Mac. Use **+** or **−** on the camera preview to zoom. Drag your picture to center yourself. Set a countdown and click **Start recording**.

Drag the camera thumbnail to move the pause and stop buttons. When you share a whole display, look for **● REC** in the menu bar. This keeps the controls out of your video. Click the Dock icon to bring them back. Floating controls on a shared display can appear in the recording.

## Help viewers follow your clicks

- **Show pointer** lets people see your cursor. **Highlight clicks** adds a short glow where you click.
- **Zoom on click** brings a small button or menu closer. Try **1.6×** and press the little play button beside the slider to see how it feels.
- After recording, select a block on the **Zoom** row. Change how far it zooms and how fast it moves. Turn off **Follow pointer** to stay on one spot. To add a zoom anywhere, pause there and choose **Add zoom at playhead**.

Click effects save the time and place of clicks inside the recorded area. Click zoom also saves up to 1.6 seconds of pointer movement after each click.

## Cut a mistake or hide the camera

The blue row is your screen. The green row is your camera. Keep them **Linked** to cut both together. Pause just before a mistake, click **Split**, then split again at the end of the mistake. Select the middle piece and click **Delete**.

![Wide video with screen and camera side by side, separate timeline rows, and camera position controls](docs/images/editor.jpg)

To hide your face for part of the video, turn off **Linked**, select the camera clip and choose **Hide**. The screen fills the space. Use the speaker button to keep your voice or mute it. Choose **Restore** to bring the picture back.

Use **Layout** to mirror, move or zoom your camera picture. Open **Audio** to adjust sound. Click the arrows beside Play to watch full screen. Press Escape to return.

## Add subtitles

1. Open **Subtitles → Transcript**. On macOS 26 or later, click **Generate local subtitles** to turn your microphone recording into English captions. Your Mac may need to download Apple’s US English speech files first. Your audio stays on your Mac.
2. Check the words and their timing. **Remove filler words** skips words like “um” in the text. It leaves your voice alone. Generated and imported subtitles show up to four words at a time.
3. Open **Style** to change the size, color and position. Highlight each word as you say it. Turn on **Background pill** to put a rounded box behind the words so they’re easy to read.

![Four words over a vertical video with the spoken word in green and subtitle style controls on the right](docs/images/subtitles.jpg)

Click a color to pick one from the screen, paste a color code or save a favorite. You can also type captions yourself or use **Import SRT** on any supported Mac. An SRT file is a text file with subtitles and the time each line appears.

## Save your video

Click **Export**. For a first video, try **MP4**, **1080p**, **High** and **30 fps**. You can also choose MOV, a smaller 720p video or 60 frames per second.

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
