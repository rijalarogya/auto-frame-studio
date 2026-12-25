import CoreGraphics
import Foundation
import FrameCore
import Testing

@Suite("Camera Overlay Placement, Crop, Coordination & Overrides")
struct CameraOverlayAndOverrideTests {

  // MARK: - Free Drag Placement & Grab Offset

  @Test("Free drag preserves off-center grab offset, clamps past all 4 edges, recovers inside, and never snaps")
  func freeDragPreservesGrabOffsetWithoutSnapping() {
    let canvasSize = CGSize(width: 1920, height: 1080)
    let containerSize = CGSize(width: 1200, height: 900) // letterboxed 16:9 inside 4:3
    let videoRect = CameraPlacementGeometry.fittedVideoRect(canvasSize: canvasSize, in: containerSize)
    #expect(abs(videoRect.minX - 0) < 1e-4)
    #expect(abs(videoRect.minY - 112.5) < 1e-4)
    #expect(abs(videoRect.width - 1200) < 1e-4)
    #expect(abs(videoRect.height - 675) < 1e-4)

    let initialBubble = CameraBubble(size: 0.28, x: 0.37, y: 0.41)
    let style = CameraOverlayStyle(shape: .roundedRectangle, cornerRadius: 0.20)
    let overlaySize = CameraPlacementGeometry.overlaySize(for: initialBubble, style: style, in: canvasSize)
    let initialCanvasRect = CameraPlacementGeometry.overlayFrame(for: initialBubble, style: style, in: canvasSize)
    let initialContainerRect = CameraPlacementGeometry.canvasToContainer(
      initialCanvasRect,
      videoRect: videoRect,
      canvasSize: canvasSize
    )

    // Off-center grab inside the overlay (73% across, 29% down).
    let grabOffset = CGSize(
      width: initialContainerRect.width * 0.73,
      height: initialContainerRect.height * 0.29
    )
    let startPointer = CGPoint(
      x: initialContainerRect.minX + grabOffset.width,
      y: initialContainerRect.minY + grabOffset.height
    )

    // Zero movement must keep exact bubble coordinates (no recentering jump).
    let stationary = CameraPlacementGeometry.draggedBubble(
      from: initialBubble,
      grabOffsetInContainer: grabOffset,
      pointerInContainer: startPointer,
      overlaySizeInCanvas: overlaySize,
      videoRect: videoRect,
      canvasSize: canvasSize
    )
    #expect(abs(stationary.x - initialBubble.x) < 1e-5)
    #expect(abs(stationary.y - initialBubble.y) < 1e-5)
    #expect(stationary.size == initialBubble.size)

    // Drag to non-anchor positions, including points right next to edges & quick anchors,
    // verifying zero forced snapping to edges or 9-point anchors.
    let travelW = canvasSize.width - overlaySize.width
    let travelH = canvasSize.height - overlaySize.height
    let scaleX = videoRect.width / canvasSize.width
    let scaleY = videoRect.height / canvasSize.height

    let interiorTargets: [(CGFloat, CGFloat)] = [
      (0.015, 0.022), // very close to top-left edge/anchor
      (0.043, 0.491), // very close to middle-left anchor
      (0.507, 0.513), // very close to center anchor
      (0.684, 0.239), // arbitrary interior point
      (0.963, 0.948), // very close to bottom-right edge/anchor
    ]

    for (tx, ty) in interiorTargets {
      let targetCanvasOrigin = CGPoint(x: travelW * tx, y: travelH * ty)
      let pointer = CGPoint(
        x: videoRect.minX + targetCanvasOrigin.x * scaleX + grabOffset.width,
        y: videoRect.minY + targetCanvasOrigin.y * scaleY + grabOffset.height
      )
      let dragged = CameraPlacementGeometry.draggedBubble(
        from: initialBubble,
        grabOffsetInContainer: grabOffset,
        pointerInContainer: pointer,
        overlaySizeInCanvas: overlaySize,
        videoRect: videoRect,
        canvasSize: canvasSize
      )
      #expect(abs(dragged.x - tx) < 1e-5)
      #expect(abs(dragged.y - ty) < 1e-5)
    }

    // Drag past all 4 edges: clamps cleanly to [0, 1] without NaN or wrap-around.
    let pastLeft = CameraPlacementGeometry.draggedBubble(
      from: initialBubble,
      grabOffsetInContainer: grabOffset,
      pointerInContainer: CGPoint(x: videoRect.minX - 500, y: startPointer.y),
      overlaySizeInCanvas: overlaySize,
      videoRect: videoRect,
      canvasSize: canvasSize
    )
    #expect(pastLeft.x == 0)
    #expect(abs(pastLeft.y - initialBubble.y) < 1e-5)

    let pastRight = CameraPlacementGeometry.draggedBubble(
      from: initialBubble,
      grabOffsetInContainer: grabOffset,
      pointerInContainer: CGPoint(x: videoRect.maxX + 500, y: startPointer.y),
      overlaySizeInCanvas: overlaySize,
      videoRect: videoRect,
      canvasSize: canvasSize
    )
    #expect(pastRight.x == 1)
    #expect(abs(pastRight.y - initialBubble.y) < 1e-5)

    let pastTop = CameraPlacementGeometry.draggedBubble(
      from: initialBubble,
      grabOffsetInContainer: grabOffset,
      pointerInContainer: CGPoint(x: startPointer.x, y: videoRect.minY - 500),
      overlaySizeInCanvas: overlaySize,
      videoRect: videoRect,
      canvasSize: canvasSize
    )
    #expect(abs(pastTop.x - initialBubble.x) < 1e-5)
    #expect(pastTop.y == 0)

    let pastBottom = CameraPlacementGeometry.draggedBubble(
      from: initialBubble,
      grabOffsetInContainer: grabOffset,
      pointerInContainer: CGPoint(x: startPointer.x, y: videoRect.maxY + 500),
      overlaySizeInCanvas: overlaySize,
      videoRect: videoRect,
      canvasSize: canvasSize
    )
    #expect(abs(pastBottom.x - initialBubble.x) < 1e-5)
    #expect(pastBottom.y == 1)

    // Drag back inside using the exact same grab offset: recovers exact interior target cleanly.
    let returnX: CGFloat = 0.618
    let returnY: CGFloat = 0.273
    let returnPointer = CGPoint(
      x: videoRect.minX + travelW * returnX * scaleX + grabOffset.width,
      y: videoRect.minY + travelH * returnY * scaleY + grabOffset.height
    )
    let returned = CameraPlacementGeometry.draggedBubble(
      from: initialBubble,
      grabOffsetInContainer: grabOffset,
      pointerInContainer: returnPointer,
      overlaySizeInCanvas: overlaySize,
      videoRect: videoRect,
      canvasSize: canvasSize
    )
    #expect(abs(returned.x - returnX) < 1e-5)
    #expect(abs(returned.y - returnY) < 1e-5)
  }

  // MARK: - Letterboxing / Pillarboxing Containment

  @Test("Overlay frame stays strictly inside canvas across 16:9, 9:16, 1:1, and 4:5 canvases in varying containers")
  func letterboxAndPillarboxContainment() {
    let canvases: [CGSize] = [
      CGSize(width: 1920, height: 1080), // 16:9
      CGSize(width: 1080, height: 1920), // 9:16
      CGSize(width: 1080, height: 1080), // 1:1
      CGSize(width: 1080, height: 1350), // 4:5
    ]
    let containers: [CGSize] = [
      CGSize(width: 1600, height: 600),  // ultra-wide pillarbox
      CGSize(width: 600, height: 1400),  // tall letterbox
      CGSize(width: 900, height: 900),   // square container
      CGSize(width: 320, height: 240),   // compact 4:3 container
    ]
    let sizes: [CGFloat] = [0.15, 0.28, 0.55]

    for canvas in canvases {
      for container in containers {
        let videoRect = CameraPlacementGeometry.fittedVideoRect(canvasSize: canvas, in: container)
        #expect(videoRect.minX >= -1e-4)
        #expect(videoRect.minY >= -1e-4)
        #expect(videoRect.maxX <= container.width + 1e-4)
        #expect(videoRect.maxY <= container.height + 1e-4)
        #expect(abs((videoRect.width / videoRect.height) - (canvas.width / canvas.height)) < 1e-4)
        #expect(abs(videoRect.midX - container.width * 0.5) < 1e-4)
        #expect(abs(videoRect.midY - container.height * 0.5) < 1e-4)

        let probes: [CGPoint] = [
          CGPoint(x: -300, y: -300),
          CGPoint(x: 0, y: 0), // inside letterbox/pillarbox margin
          CGPoint(x: container.width, y: container.height),
          CGPoint(x: container.width + 300, y: container.height + 300),
          CGPoint(x: videoRect.minX + videoRect.width * 0.25, y: videoRect.minY + videoRect.height * 0.75),
          CGPoint(x: videoRect.midX, y: videoRect.midY),
        ]

        for shape in CameraShape.allCases {
          let style = CameraOverlayStyle(shape: shape)
          for sz in sizes {
            let initial = CameraBubble(size: sz, x: 0.5, y: 0.5)
            let overlaySize = CameraPlacementGeometry.overlaySize(for: initial, style: style, in: canvas)
            for pointer in probes {
              let dragged = CameraPlacementGeometry.draggedBubble(
                from: initial,
                grabOffsetInContainer: CGSize(width: 17, height: 11),
                pointerInContainer: pointer,
                overlaySizeInCanvas: overlaySize,
                videoRect: videoRect,
                canvasSize: canvas
              )
              let frame = CameraPlacementGeometry.overlayFrame(for: dragged, style: style, in: canvas)
              #expect(frame.width > 0 && frame.height > 0)
              #expect(frame.minX >= -1e-4)
              #expect(frame.minY >= -1e-4)
              #expect(frame.maxX <= canvas.width + 1e-4)
              #expect(frame.maxY <= canvas.height + 1e-4)

              let inContainer = CameraPlacementGeometry.canvasToContainer(
                frame,
                videoRect: videoRect,
                canvasSize: canvas
              )
              #expect(inContainer.minX >= videoRect.minX - 1e-3)
              #expect(inContainer.minY >= videoRect.minY - 1e-3)
              #expect(inContainer.maxX <= videoRect.maxX + 1e-3)
              #expect(inContainer.maxY <= videoRect.maxY + 1e-3)
            }
          }
        }
      }
    }
  }

  // MARK: - 9 Anchor Shortcuts

  @Test("All 9 CameraAnchor shortcuts stay strictly inside vertical and horizontal canvases for all shapes")
  func allNineAnchorsContainAllShapes() {
    #expect(CameraAnchor.allCases.count == 9)
    let canvases = [
      CGSize(width: 1080, height: 1920), // vertical
      CGSize(width: 1920, height: 1080), // horizontal
    ]
    let sizes: [CGFloat] = [0.15, 0.28, 0.55]

    for canvas in canvases {
      for shape in CameraShape.allCases {
        let style = CameraOverlayStyle(shape: shape)
        for sz in sizes {
          let base = CameraBubble(size: sz, x: 0.5, y: 0.5)
          let overlaySize = CameraPlacementGeometry.overlaySize(for: base, style: style, in: canvas)

          for anchor in CameraAnchor.allCases {
            let anchored = CameraPlacementGeometry.anchoredBubble(
              base,
              to: anchor,
              marginFraction: 0.04,
              overlaySizeInCanvas: overlaySize,
              in: canvas
            )
            let frame = CameraPlacementGeometry.overlayFrame(for: anchored, style: style, in: canvas)
            #expect(frame.minX >= -1e-4)
            #expect(frame.minY >= -1e-4)
            #expect(frame.maxX <= canvas.width + 1e-4)
            #expect(frame.maxY <= canvas.height + 1e-4)

            let pos = anchor.normalizedPosition
            if pos.x == 0.5 {
              #expect(abs(frame.midX - canvas.width * 0.5) < 1e-3)
            } else if pos.x == 0.0 {
              #expect(frame.midX < canvas.width * 0.5)
            } else {
              #expect(frame.midX > canvas.width * 0.5)
            }

            if pos.y == 0.5 {
              #expect(abs(frame.midY - canvas.height * 0.5) < 1e-3)
            } else if pos.y == 0.0 {
              #expect(frame.midY < canvas.height * 0.5)
            } else {
              #expect(frame.midY > canvas.height * 0.5)
            }
          }
        }
      }
    }
  }

  // MARK: - Precision Nudging & Edge Clamping

  @Test("nudgedBubble moves by exact 1px, 4px, and 24px steps and clamps at all 4 canvas edges")
  func nudgedBubblePrecisionAndEdgeClamping() {
    let canvas = CGSize(width: 1920, height: 1080)
    let style = CameraOverlayStyle(shape: .roundedRectangle, cornerRadius: 0.18)
    let centerBubble = CameraBubble(size: 0.28, x: 0.5, y: 0.5)
    let overlaySize = CameraPlacementGeometry.overlaySize(for: centerBubble, style: style, in: canvas)
    let baseFrame = CameraPlacementGeometry.overlayFrame(for: centerBubble, style: style, in: canvas)

    for step in [CGFloat(1), CGFloat(4), CGFloat(24)] {
      let right = CameraPlacementGeometry.nudgedBubble(
        centerBubble,
        deltaCanvasPixels: CGSize(width: step, height: 0),
        overlaySizeInCanvas: overlaySize,
        in: canvas
      )
      let rightFrame = CameraPlacementGeometry.overlayFrame(for: right, style: style, in: canvas)
      #expect(abs((rightFrame.minX - baseFrame.minX) - step) < 1e-3)
      #expect(abs(rightFrame.minY - baseFrame.minY) < 1e-3)

      let backLeft = CameraPlacementGeometry.nudgedBubble(
        right,
        deltaCanvasPixels: CGSize(width: -step, height: 0),
        overlaySizeInCanvas: overlaySize,
        in: canvas
      )
      let backLeftFrame = CameraPlacementGeometry.overlayFrame(for: backLeft, style: style, in: canvas)
      #expect(abs(backLeftFrame.minX - baseFrame.minX) < 1e-3)

      let down = CameraPlacementGeometry.nudgedBubble(
        centerBubble,
        deltaCanvasPixels: CGSize(width: 0, height: step),
        overlaySizeInCanvas: overlaySize,
        in: canvas
      )
      let downFrame = CameraPlacementGeometry.overlayFrame(for: down, style: style, in: canvas)
      #expect(abs(downFrame.minX - baseFrame.minX) < 1e-3)
      #expect(abs((downFrame.minY - baseFrame.minY) - step) < 1e-3)

      let backUp = CameraPlacementGeometry.nudgedBubble(
        down,
        deltaCanvasPixels: CGSize(width: 0, height: -step),
        overlaySizeInCanvas: overlaySize,
        in: canvas
      )
      let backUpFrame = CameraPlacementGeometry.overlayFrame(for: backUp, style: style, in: canvas)
      #expect(abs(backUpFrame.minY - baseFrame.minY) < 1e-3)
    }

    // Clamping at all 4 edges.
    let clampLeft = CameraPlacementGeometry.nudgedBubble(
      CameraBubble(size: 0.28, x: 0, y: 0.5),
      deltaCanvasPixels: CGSize(width: -24, height: 0),
      overlaySizeInCanvas: overlaySize,
      in: canvas
    )
    #expect(clampLeft.x == 0)
    #expect(abs(CameraPlacementGeometry.overlayFrame(for: clampLeft, style: style, in: canvas).minX) < 1e-5)

    let clampRight = CameraPlacementGeometry.nudgedBubble(
      CameraBubble(size: 0.28, x: 1, y: 0.5),
      deltaCanvasPixels: CGSize(width: 24, height: 0),
      overlaySizeInCanvas: overlaySize,
      in: canvas
    )
    #expect(clampRight.x == 1)
    #expect(abs(CameraPlacementGeometry.overlayFrame(for: clampRight, style: style, in: canvas).maxX - canvas.width) < 1e-4)

    let clampTop = CameraPlacementGeometry.nudgedBubble(
      CameraBubble(size: 0.28, x: 0.5, y: 0),
      deltaCanvasPixels: CGSize(width: 0, height: -24),
      overlaySizeInCanvas: overlaySize,
      in: canvas
    )
    #expect(clampTop.y == 0)
    #expect(abs(CameraPlacementGeometry.overlayFrame(for: clampTop, style: style, in: canvas).minY) < 1e-5)

    let clampBottom = CameraPlacementGeometry.nudgedBubble(
      CameraBubble(size: 0.28, x: 0.5, y: 1),
      deltaCanvasPixels: CGSize(width: 0, height: 24),
      overlaySizeInCanvas: overlaySize,
      in: canvas
    )
    #expect(clampBottom.y == 1)
    #expect(abs(CameraPlacementGeometry.overlayFrame(for: clampBottom, style: style, in: canvas).maxY - canvas.height) < 1e-4)
  }

  // MARK: - Source Crop Handles, Aspect Lock, Pan & Transform Separation

  @Test("CameraSourceCrop supports all 8 CropHandle resizes, aspect locks (1:1, 16:9, 9:16), pan clamping, and reset")
  func sourceCropHandlesAspectLockPanAndReset() throws {
    let sourceSize = CGSize(width: 1280, height: 720)
    #expect(CropHandle.allCases.count == 8)

    // 1. Free resize for all 8 handles anchors opposite edges and updates target edge(s).
    let baseFree = CameraSourceCrop(x: 0.20, y: 0.20, width: 0.60, height: 0.60, aspect: .free)
    let freeCases: [(CropHandle, CGSize, CGFloat, CGFloat, CGFloat, CGFloat)] = [
      (.topLeft, CGSize(width: 0.05, height: 0.04), 0.25, 0.24, 0.55, 0.56),
      (.top, CGSize(width: 0.10, height: 0.05), 0.20, 0.25, 0.60, 0.55),
      (.topRight, CGSize(width: -0.05, height: 0.04), 0.20, 0.24, 0.55, 0.56),
      (.right, CGSize(width: -0.06, height: 0.10), 0.20, 0.20, 0.54, 0.60),
      (.bottomRight, CGSize(width: -0.05, height: -0.04), 0.20, 0.20, 0.55, 0.56),
      (.bottom, CGSize(width: 0.10, height: -0.05), 0.20, 0.20, 0.60, 0.55),
      (.bottomLeft, CGSize(width: 0.05, height: -0.04), 0.25, 0.20, 0.55, 0.56),
      (.left, CGSize(width: 0.06, height: 0.10), 0.26, 0.20, 0.54, 0.60),
    ]

    for (handle, delta, expX, expY, expW, expH) in freeCases {
      let resized = baseFree.resized(handle: handle, deltaNormalized: delta, sourceSize: sourceSize)
      #expect(abs(resized.x - expX) < 1e-5)
      #expect(abs(resized.y - expY) < 1e-5)
      #expect(abs(resized.width - expW) < 1e-5)
      #expect(abs(resized.height - expH) < 1e-5)
      #expect(resized.aspect == .free)
    }

    // Over-shrinking clamps to minimumExtent (0.15).
    let overShrunk = baseFree.resized(
      handle: .bottomRight,
      deltaNormalized: CGSize(width: -0.95, height: -0.95),
      sourceSize: sourceSize
    )
    #expect(abs(overShrunk.width - CameraSourceCrop.minimumExtent) < 1e-5)
    #expect(abs(overShrunk.height - CameraSourceCrop.minimumExtent) < 1e-5)

    // 2. Aspect-locked resize for 1:1, 16:9, and 9:16 across all 8 handles.
    let lockedAspects: [CameraCropAspect] = [.square1x1, .landscape16x9, .portrait9x16]
    for aspect in lockedAspects {
      let expectedRatio = try #require(aspect.ratio)
      let fitted = CameraSourceCrop(x: 0.20, y: 0.20, width: 0.60, height: 0.60)
        .fittedToAspect(aspect, sourceSize: sourceSize)
      #expect(fitted.aspect == aspect)
      #expect(abs(fitted.effectiveAspectRatio(for: sourceSize) - expectedRatio) < 1e-3)
      #expect(fitted.x >= -1e-6 && fitted.y >= -1e-6)
      #expect(fitted.x + fitted.width <= 1 + 1e-6 && fitted.y + fitted.height <= 1 + 1e-6)

      for handle in CropHandle.allCases {
        for delta in [CGSize(width: 0.04, height: 0.04), CGSize(width: -0.04, height: -0.04)] {
          let resized = fitted.resized(handle: handle, deltaNormalized: delta, sourceSize: sourceSize)
          #expect(resized.aspect == aspect)
          #expect(resized.x >= -1e-6 && resized.y >= -1e-6)
          #expect(resized.x + resized.width <= 1 + 1e-6)
          #expect(resized.y + resized.height <= 1 + 1e-6)
          #expect(resized.width >= CameraSourceCrop.minimumExtent - 1e-6)
          #expect(resized.height >= CameraSourceCrop.minimumExtent - 1e-6)
          #expect(abs(resized.effectiveAspectRatio(for: sourceSize) - expectedRatio) < 1e-2)
        }
      }
    }

    // 3. Pan clamping preserves dimensions & aspect.
    let cropped = CameraSourceCrop(x: 0.25, y: 0.30, width: 0.40, height: 0.35, aspect: .square1x1)
    let pannedIn = cropped.panned(by: CGSize(width: 0.05, height: -0.10))
    #expect(abs(pannedIn.x - 0.30) < 1e-5)
    #expect(abs(pannedIn.y - 0.20) < 1e-5)
    #expect(pannedIn.width == cropped.width && pannedIn.height == cropped.height && pannedIn.aspect == .square1x1)

    let pannedTopLeft = cropped.panned(by: CGSize(width: -10, height: -10))
    #expect(pannedTopLeft.x == 0 && pannedTopLeft.y == 0)
    #expect(pannedTopLeft.width == cropped.width && pannedTopLeft.height == cropped.height)

    let pannedBottomRight = cropped.panned(by: CGSize(width: 10, height: 10))
    #expect(abs(pannedBottomRight.x - (1.0 - cropped.width)) < 1e-5)
    #expect(abs(pannedBottomRight.y - (1.0 - cropped.height)) < 1e-5)

    // 4. Reset to .full and effectiveAspectRatio behavior.
    let full = CameraSourceCrop.full
    #expect(full.isFull)
    #expect(abs(full.effectiveAspectRatio(for: sourceSize) - (16.0 / 9.0)) < 1e-5)
    #expect(abs(full.effectiveAspectRatio(for: .zero) - 1.0) < 1e-5)
    #expect(!cropped.isFull)
  }

  @Test("Overlay placement is independent of CameraSourceCrop and CameraTransform.panned preserves all overlay fields")
  func overlayPlacementAndTransformPannedPreserveFields() {
    let bubble = CameraBubble(size: 0.32, x: 0.18, y: 0.77)
    let style = CameraOverlayStyle(
      shape: .roundedRectangle,
      cornerRadius: 0.24,
      border: CameraBorderStyle(width: 5, colorHex: "#C8E94A", opacity: 0.9),
      shadow: CameraShadowStyle(radius: 18, opacity: 0.45, offsetY: 10)
    )
    let crop = CameraSourceCrop(x: 0.10, y: 0.15, width: 0.55, height: 0.65, aspect: .landscape4x3)
    let coordination = CameraZoomCoordination(
      mode: .customZoomed,
      zoomedSize: 0.18,
      zoomedX: 0.06,
      zoomedY: 0.08,
      zoomedOpacity: 0.85
    )

    var transform = CameraTransform(
      mirrored: false,
      scale: 1.5,
      panX: 0.1,
      panY: -0.1,
      bubble: bubble,
      overlayStyle: style,
      sourceCrop: crop,
      zoomCoordination: coordination
    )

    // Adjusting sourceCrop does not mutate overlay placement.
    transform.sourceCrop = crop.panned(by: CGSize(width: 0.12, height: -0.05))
    #expect(transform.bubble == bubble)

    // Moving overlay bubble does not mutate sourceCrop.
    let updatedCrop = transform.sourceCrop
    transform.bubble = CameraBubble(size: 0.32, x: 0.84, y: 0.22)
    #expect(transform.sourceCrop == updatedCrop)

    // CameraTransform.panned updates panX/panY while preserving bubble, overlayStyle, sourceCrop, and zoomCoordination.
    let panned = transform.panned(by: CGSize(width: 20, height: -10), overflow: CGSize(width: 200, height: 100))
    #expect(abs(panned.panX - 0.2) < 1e-5)
    #expect(abs(panned.panY - (-0.2)) < 1e-5)
    #expect(panned.mirrored == transform.mirrored)
    #expect(panned.scale == transform.scale)
    #expect(panned.bubble == transform.bubble)
    #expect(panned.overlayStyle == style)
    #expect(panned.sourceCrop == updatedCrop)
    #expect(panned.zoomCoordination == coordination)
  }

  // MARK: - Backward-Compatible Codable & Full Round-Trip

  @Test("Legacy CameraTransform and ProjectManifest JSON decode cleanly and full overlay settings round-trip")
  func backwardCompatibleCodableAndFullRoundTrip() throws {
    // 1. Legacy CameraTransform JSON without new fields.
    let legacyTransformJSON = Data(#"{"mirrored":true,"scale":1,"panX":0,"panY":0}"#.utf8)
    let legacyTransform = try JSONDecoder().decode(CameraTransform.self, from: legacyTransformJSON)
    #expect(legacyTransform.mirrored == true)
    #expect(legacyTransform.scale == 1.0)
    #expect(legacyTransform.panX == 0)
    #expect(legacyTransform.panY == 0)
    #expect(legacyTransform.bubble == nil)
    #expect(legacyTransform.overlayStyle == .defaultCircle)
    #expect(legacyTransform.sourceCrop == .full)
    #expect(legacyTransform.zoomCoordination == .fixed)

    // 2. Full round-trip of all CameraTransform overlay/crop/zoomCoordination fields.
    let richTransform = CameraTransform(
      mirrored: false,
      scale: 1.8,
      panX: -0.25,
      panY: 0.15,
      bubble: CameraBubble(size: 0.34, x: 0.72, y: 0.19),
      overlayStyle: CameraOverlayStyle(
        shape: .roundedRectangle,
        cornerRadius: 0.28,
        border: CameraBorderStyle(width: 8, colorHex: "#C8E94A", opacity: 0.92),
        shadow: CameraShadowStyle(radius: 26, opacity: 0.55, offsetY: 12)
      ),
      sourceCrop: CameraSourceCrop(x: 0.12, y: 0.08, width: 0.64, height: 0.70, aspect: .square1x1),
      zoomCoordination: CameraZoomCoordination(
        mode: .customZoomed,
        zoomedSize: 0.19,
        zoomedX: 0.05,
        zoomedY: 0.91,
        zoomedOpacity: 0.78
      )
    )
    let encodedTransform = try JSONEncoder().encode(richTransform)
    let decodedTransform = try JSONDecoder().decode(CameraTransform.self, from: encodedTransform)
    #expect(decodedTransform == richTransform)

    // 3. Legacy ProjectManifest JSON missing cameraOverridesJSON, compositionJSON, and cursorCaptureJSON.
    let sampleManifest = makeSampleManifest()
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let fullManifestData = try encoder.encode(sampleManifest)

    var jsonObject = try #require(JSONSerialization.jsonObject(with: fullManifestData) as? [String: Any])
    jsonObject.removeValue(forKey: "cameraOverridesJSON")
    jsonObject.removeValue(forKey: "compositionJSON")
    jsonObject.removeValue(forKey: "cursorCaptureJSON")
    jsonObject["cameraTransform"] = ["mirrored": true, "scale": 1, "panX": 0, "panY": 0]
    let legacyManifestData = try JSONSerialization.data(withJSONObject: jsonObject)

    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decodedManifest = try decoder.decode(ProjectManifest.self, from: legacyManifestData)
    #expect(decodedManifest.cameraOverridesJSON == nil)
    #expect(decodedManifest.compositionJSON == nil)
    #expect(decodedManifest.cursorCaptureJSON == nil)
    #expect(decodedManifest.cameraTransform.overlayStyle == .defaultCircle)
    #expect(decodedManifest.cameraTransform.sourceCrop == .full)
    #expect(decodedManifest.cameraTransform.zoomCoordination == .fixed)
    #expect(decodedManifest.loadCameraOverrides().overrides.isEmpty)
    #expect(decodedManifest.loadComposition() == .default)
    #expect(decodedManifest.loadComposition().isIdentity)
    #expect(decodedManifest.hasBakedSystemCursor == true)
  }

  // MARK: - Per-Segment Camera Overrides Across Splits & Ripple Deletes

  @Test("CameraOverrideTrack resolves global vs segment overrides, eases across continuous splits, and hard-cuts across ripple deletes")
  func overrideTrackSplitsInterpolationAndRippleDeletes() throws {
    let global = CameraTransform(bubble: CameraBubble(size: 0.30, x: 0.90, y: 0.90))
    let middleOverride = CameraTransform(
      mirrored: false,
      bubble: CameraBubble(size: 0.22, x: 0.10, y: 0.10),
      overlayStyle: CameraOverlayStyle(shape: .roundedRectangle, cornerRadius: 0.20)
    )
    let tailOverride = CameraTransform(
      bubble: CameraBubble(size: 0.26, x: 0.20, y: 0.80),
      overlayStyle: CameraOverlayStyle(shape: .rectangle)
    )

    // 1. Continuous blade splits at 2.0s and 4.0s on a 6.0s timeline -> 3 clips, 1 continuous range.
    var timeline = EditTimeline(sourceDuration: 6.0)
    let didSplit1 = timeline.split(atOutputTime: 2.0)
    let didSplit2 = timeline.split(atOutputTime: 4.0)
    #expect(didSplit1)
    #expect(didSplit2)
    let clips = timeline.layers.clips(.camera, in: timeline)
    #expect(clips.count == 3)

    var track = CameraOverrideTrack(transitionDuration: 0.20)
    track.setOverride(middleOverride, for: clips[1])
    #expect(track.override(for: clips[0]) == nil)
    #expect(track.override(for: clips[1])?.transform == middleOverride)
    #expect(track.override(for: clips[2]) == nil)

    // Interior samples match exact global / segment overrides.
    #expect(track.resolvedTransform(atOutputTime: 1.0, timeline: timeline, global: global) == global)
    #expect(track.resolvedTransform(atOutputTime: 3.0, timeline: timeline, global: global) == middleOverride)
    #expect(track.resolvedTransform(atOutputTime: 5.0, timeline: timeline, global: global) == global)

    // Smooth ease-in-out across continuous boundary at t = 2.0 (half-window = 0.10 -> [1.90, 2.10]).
    // u(1.95) = 0.25 -> eased = 0.25^2 * (3 - 0.5) = 0.15625
    // u(2.00) = 0.50 -> eased = 0.50
    // u(2.05) = 0.75 -> eased = 0.75^2 * (3 - 1.5) = 0.84375
    let at195 = try #require(track.resolvedTransform(atOutputTime: 1.95, timeline: timeline, global: global).bubble)
    let at200 = try #require(track.resolvedTransform(atOutputTime: 2.00, timeline: timeline, global: global).bubble)
    let at205 = try #require(track.resolvedTransform(atOutputTime: 2.05, timeline: timeline, global: global).bubble)

    let expX195: CGFloat = 0.90 + (0.10 - 0.90) * 0.15625
    let expX200: CGFloat = 0.50
    let expX205: CGFloat = 0.90 + (0.10 - 0.90) * 0.84375
    #expect(abs(at195.x - expX195) < 1e-4)
    #expect(abs(at195.y - expX195) < 1e-4)
    #expect(abs(at200.x - expX200) < 1e-4)
    #expect(abs(at200.y - expX200) < 1e-4)
    #expect(abs(at200.size - 0.26) < 1e-4)
    #expect(abs(at205.x - expX205) < 1e-4)
    #expect(abs(at205.y - expX205) < 1e-4)
    #expect(at195.x > at200.x && at200.x > at205.x)

    // Symmetric ease back from middle override into global across t = 4.0.
    let at400 = try #require(track.resolvedTransform(atOutputTime: 4.00, timeline: timeline, global: global).bubble)
    #expect(abs(at400.x - 0.50) < 1e-4)
    #expect(abs(at400.y - 0.50) < 1e-4)

    // 2. Ripple delete the middle segment [2..4] so remaining [0..2] and [4..6] are discontinuous.
    track.setOverride(tailOverride, for: clips[2])
    track.removeOverride(for: clips[1])
    #expect(track.overrides.count == 1)

    let middleSegmentID = timeline.segments[1].id
    let didRipple = timeline.rippleDelete(segmentID: middleSegmentID)
    #expect(didRipple)
    #expect(abs(timeline.outputDuration - 4.0) < 1e-6)
    #expect(timeline.continuousRanges.count == 2)

    // Just before the ripple-deleted cut (output 1.98 -> source 1.98) stays pure global (no interpolation bleed).
    let beforeRippleCut = track.resolvedTransform(atOutputTime: 1.98, timeline: timeline, global: global)
    #expect(beforeRippleCut == global)

    // Just after the ripple-deleted cut (output 2.02 -> source 4.02) switches immediately to tailOverride.
    let afterRippleCut = track.resolvedTransform(atOutputTime: 2.02, timeline: timeline, global: global)
    #expect(afterRippleCut == tailOverride)
    #expect(track.resolvedTransform(atOutputTime: 3.5, timeline: timeline, global: global) == tailOverride)

    // 3. Manifest persistence bumps revision and round-trips overrides.
    var manifest = makeSampleManifest()
    let revBefore = manifest.revision
    manifest.saveCameraOverrides(track)
    #expect(manifest.revision == revBefore + 1)
    #expect(manifest.loadCameraOverrides() == track)
  }

  // MARK: - Zoom Coordination

  @Test("CameraPlacementGeometry.coordinatedBubble handles stayFixed, shrink, avoidZoomFocus, and customZoomed across zoomProgress 0, 0.5, 1")
  func coordinatedBubbleAllModes() {
    let canvas = CGSize(width: 1920, height: 1080)
    let resting = CameraBubble(size: 0.30, x: 0.92, y: 0.90)

    // 1. stayFixed ignores zoomProgress and focus.
    let stayCoord = CameraZoomCoordination(mode: .stayFixed, zoomedSize: 0.16, zoomedOpacity: 0.5)
    for progress in [CGFloat(0), CGFloat(0.5), CGFloat(1.0)] {
      let res = CameraPlacementGeometry.coordinatedBubble(
        resting: resting,
        coordination: stayCoord,
        zoomProgress: progress,
        zoomFocus: CGPoint(x: 0.90, y: 0.90),
        in: canvas
      )
      #expect(res.bubble == resting)
      #expect(abs(res.opacity - 1.0) < 1e-6)
    }

    // 2. shrink scales size and opacity linearly with zoomProgress while preserving position.
    let shrinkCoord = CameraZoomCoordination(mode: .shrink, zoomedSize: 0.18, zoomedOpacity: 0.70)
    let shrink0 = CameraPlacementGeometry.coordinatedBubble(
      resting: resting, coordination: shrinkCoord, zoomProgress: 0, zoomFocus: CGPoint(x: 0.5, y: 0.5), in: canvas
    )
    let shrinkHalf = CameraPlacementGeometry.coordinatedBubble(
      resting: resting, coordination: shrinkCoord, zoomProgress: 0.5, zoomFocus: CGPoint(x: 0.5, y: 0.5), in: canvas
    )
    let shrink1 = CameraPlacementGeometry.coordinatedBubble(
      resting: resting, coordination: shrinkCoord, zoomProgress: 1.0, zoomFocus: CGPoint(x: 0.5, y: 0.5), in: canvas
    )
    #expect(shrink0.bubble == resting && abs(shrink0.opacity - 1.0) < 1e-6)
    #expect(abs(shrinkHalf.bubble.size - 0.24) < 1e-5)
    #expect(abs(shrinkHalf.bubble.x - resting.x) < 1e-5 && abs(shrinkHalf.bubble.y - resting.y) < 1e-5)
    #expect(abs(shrinkHalf.opacity - 0.85) < 1e-5)
    #expect(abs(shrink1.bubble.size - 0.18) < 1e-5)
    #expect(abs(shrink1.bubble.x - resting.x) < 1e-5 && abs(shrink1.bubble.y - resting.y) < 1e-5)
    #expect(abs(shrink1.opacity - 0.70) < 1e-5)

    // 3. avoidZoomFocus: non-colliding focus stays put across all progress values.
    let avoidCoord = CameraZoomCoordination(mode: .avoidZoomFocus, zoomedSize: 0.20, zoomedOpacity: 0.75)
    let farFocus = CGPoint(x: 0.10, y: 0.10)
    for progress in [CGFloat(0), CGFloat(0.5), CGFloat(1.0)] {
      let res = CameraPlacementGeometry.coordinatedBubble(
        resting: resting,
        coordination: avoidCoord,
        zoomProgress: progress,
        zoomFocus: farFocus,
        in: canvas
      )
      #expect(res.bubble == resting)
      #expect(abs(res.opacity - 1.0) < 1e-6)
    }

    // avoidZoomFocus: colliding focus moves camera away to opposite horizontal side and shrinks.
    let collidingFocus = CGPoint(x: 0.88, y: 0.88)
    let avoid0 = CameraPlacementGeometry.coordinatedBubble(
      resting: resting, coordination: avoidCoord, zoomProgress: 0, zoomFocus: collidingFocus, in: canvas
    )
    let avoidHalf = CameraPlacementGeometry.coordinatedBubble(
      resting: resting, coordination: avoidCoord, zoomProgress: 0.5, zoomFocus: collidingFocus, in: canvas
    )
    let avoid1 = CameraPlacementGeometry.coordinatedBubble(
      resting: resting, coordination: avoidCoord, zoomProgress: 1.0, zoomFocus: collidingFocus, in: canvas
    )
    #expect(avoid0.bubble == resting && abs(avoid0.opacity - 1.0) < 1e-6)
    #expect(abs(avoidHalf.bubble.size - 0.25) < 1e-5)
    #expect(abs(avoidHalf.bubble.x - 0.48) < 1e-5) // midpoint between 0.92 and 0.04
    #expect(abs(avoidHalf.opacity - 0.875) < 1e-5)
    #expect(abs(avoid1.bubble.size - 0.20) < 1e-5)
    #expect(abs(avoid1.bubble.x - 0.04) < 1e-5)
    #expect(abs(avoid1.opacity - 0.75) < 1e-5)
    let movedRect = CameraPlacementGeometry.overlayFrame(for: avoid1.bubble, in: canvas)
    let focusPointPx = CGPoint(x: collidingFocus.x * canvas.width, y: collidingFocus.y * canvas.height)
    #expect(!movedRect.contains(focusPointPx))

    // 4. customZoomed interpolates size, x, y, and opacity across 0 -> 0.5 -> 1.0.
    let customCoord = CameraZoomCoordination(
      mode: .customZoomed,
      zoomedSize: 0.18,
      zoomedX: 0.08,
      zoomedY: 0.10,
      zoomedOpacity: 0.80
    )
    let custom0 = CameraPlacementGeometry.coordinatedBubble(
      resting: resting, coordination: customCoord, zoomProgress: 0, zoomFocus: CGPoint(x: 0.5, y: 0.5), in: canvas
    )
    let customHalf = CameraPlacementGeometry.coordinatedBubble(
      resting: resting, coordination: customCoord, zoomProgress: 0.5, zoomFocus: CGPoint(x: 0.5, y: 0.5), in: canvas
    )
    let custom1 = CameraPlacementGeometry.coordinatedBubble(
      resting: resting, coordination: customCoord, zoomProgress: 1.0, zoomFocus: CGPoint(x: 0.5, y: 0.5), in: canvas
    )
    #expect(custom0.bubble == resting && abs(custom0.opacity - 1.0) < 1e-6)
    #expect(abs(customHalf.bubble.size - 0.24) < 1e-5)
    #expect(abs(customHalf.bubble.x - 0.50) < 1e-5)
    #expect(abs(customHalf.bubble.y - 0.50) < 1e-5)
    #expect(abs(customHalf.opacity - 0.90) < 1e-5)
    #expect(abs(custom1.bubble.size - 0.18) < 1e-5)
    #expect(abs(custom1.bubble.x - 0.08) < 1e-5)
    #expect(abs(custom1.bubble.y - 0.10) < 1e-5)
    #expect(abs(custom1.opacity - 0.80) < 1e-5)
  }

  // MARK: - Helpers

  private func makeSampleManifest() -> ProjectManifest {
    let display = DisplayDescriptor(
      id: 1,
      name: "Retina",
      bounds: CGRect(x: 0, y: 0, width: 1512, height: 982),
      visibleBounds: CGRect(x: 0, y: 38, width: 1512, height: 904),
      scale: 2.0,
      isPrimary: true
    )
    let snapshot = CaptureSnapshot(
      canvas: CGSize(width: 1920, height: 1080),
      orientation: .horizontal,
      screenFraction: 0.65,
      cameraEnabled: true,
      display: display,
      guide: CGRect(x: 100, y: 100, width: 1200, height: 675),
      sourceRect: CGRect(x: 100, y: 100, width: 1200, height: 675),
      captureScale: 2.0,
      fps: 30,
      durationSeconds: 6.0
    )
    return ProjectManifest(
      title: "Camera Overlay Test",
      capture: snapshot,
      tracks: ProjectTracks(
        screenRelativePath: "media/screen.mov",
        cameraRelativePath: "media/camera.mov",
        microphoneRelativePath: "media/mic.m4a"
      )
    )
  }
}

@Test("Camera hit target follows click zoom and disappears for solo and split layouts")
func visibleCameraDuringZoom() throws {
  let canvas = CGSize(width: 1920, height: 1080)
  var camera = CameraTransform(bubble: CameraBubble(size: 0.4, x: 0.9, y: 0.8))
  camera.zoomCoordination = CameraZoomCoordination(
    mode: .customZoomed, zoomedSize: 0.2, zoomedX: 0.1, zoomedY: 0.2, zoomedOpacity: 0.6
  )
  func target(_ progress: CGFloat, hidden: Bool = false, preview: Bool = false) -> CameraBubble? {
    let zoom = ZoomFrameState(viewport: .zero, progress: progress, scale: 1.5, focusPoint: .zero)
    return CameraPlacementGeometry.visibleOverlay(
      camera: camera, zoom: zoom, screenHidden: hidden, previewZoomTarget: preview,
      cameraSourceSize: canvas, in: canvas
    )?.bubble
  }
  #expect(target(0) == camera.bubble)
  let halfway = try #require(target(0.5))
  #expect(abs(halfway.x - 0.5) < 0.0001)
  #expect(abs(halfway.y - 0.5) < 0.0001)
  #expect(abs(halfway.size - 0.3) < 0.0001)
  #expect(target(0, preview: true) == target(1))
  #expect(target(1, hidden: true, preview: true) == nil)
  camera.bubble = nil
  #expect(target(1) == nil)
}
