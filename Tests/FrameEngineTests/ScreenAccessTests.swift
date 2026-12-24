import AVFoundation
import Foundation
import FrameEngine
import Testing

struct ScreenAccessTests {
  private let crop = CaptureSource.autoFrame(CGRect(x: 100, y: 30, width: 640, height: 480))
  private let window = WindowChoice(id: 42, pid: 57, name: "Test", frame: CGRect(x: 10, y: 5, width: 300, height: 400))

  @Test func deniedAccessNeverEnumeratesSources() {
    for source: CaptureSource? in [nil, crop, .entireScreen, .window(window)] {
      for granted in [false, true] {
        for declined in [false, true] {
          let route = ScreenAccess.route(granted: granted, declined: declined, selection: nil, source: source, displayID: 3)
          #expect(route == (granted && !declined ? .direct : .choose))
        }
      }
    }
  }

  @Test func displayGrantStaysOnSelectedDisplay() {
    for source: CaptureSource in [crop, .entireScreen] {
      #expect(ScreenAccess.route(granted: false, declined: true, selection: .display(3), source: source, displayID: 3) == .picked)
      #expect(ScreenAccess.route(granted: true, declined: false, selection: .display(4), source: source, displayID: 3) == .mismatch)
    }
    #expect(ScreenAccess.route(granted: false, declined: false, selection: .display(3), source: .window(window), displayID: 3) == .mismatch)
  }

  @Test func windowGrantChecksWindowAndOwner() {
    for selection: SharedTarget in [.window(42, 57), .window(42, 58), .window(43, 57)] {
      let route = ScreenAccess.route(granted: false, declined: true, selection: selection, source: .window(window), displayID: 3)
      #expect(route == (selection == .window(42, 57) ? .picked : .mismatch))
      for other: CaptureSource? in [crop, nil, .entireScreen] {
        #expect(ScreenAccess.route(granted: true, declined: false, selection: selection, source: other, displayID: 3) == .mismatch)
      }
    }
  }
}

@Test func firstLaunchRequestsOnlyEnabledUndecidedInputs() {
  for camera in [true, false] {
    for microphone in [true, false] {
      for video in [AVAuthorizationStatus.notDetermined, .denied, .restricted, .authorized] {
        for audio in [AVAuthorizationStatus.notDetermined, .denied, .restricted, .authorized] {
          let result = CapturePermissions.next(camera: camera, microphone: microphone, video: video, audio: audio)
          let expected: AVMediaType? = camera && video == .notDetermined ? .video :
            (microphone && audio == .notDetermined ? .audio : nil)
          #expect(result == expected)
        }
      }
    }
  }
}

@Test func pickerFallbackDoesNotMeanPermissionWasRevoked() {
  var access = ScreenAccessState()
  access.directCaptureDeclined(granted: true)
  #expect(access.granted)
  let gained = access.refresh(granted: true)
  #expect(!gained)
  #expect(access.declined)
  access.retry()
  #expect(access.granted && !access.declined)
}

@Test func returningFromSettingsRefreshesOncePerNewGrant() {
  var access = ScreenAccessState()
  let changes = [false, true, true].map { access.refresh(granted: $0) }
  #expect(changes == [false, true, false])
  access.directCaptureDeclined(granted: true)
  let afterDecline = [false, true, true].map { access.refresh(granted: $0) }
  #expect(afterDecline == [false, true, false])
  #expect(!access.declined)
}
