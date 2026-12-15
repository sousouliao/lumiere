import CoreGraphics
import Foundation
import Testing

@testable import LumiereMacHostCore

@Test
func selectionResizeAndTranslateRespectBoundsAndMinimumSize() {
  let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
  let initial = CGRect(x: 200, y: 150, width: 300, height: 200)

  let shrunk = RegionGeometry.resize(
    rect: initial,
    handle: .bottomRight,
    to: CGPoint(x: 205, y: 155),
    within: screen
  )
  #expect(shrunk.width == RegionTheme.minimumSelectionWidth)
  #expect(shrunk.height == RegionTheme.minimumSelectionHeight)

  let moved = RegionGeometry.translate(
    rect: initial,
    by: CGPoint(x: 5000, y: -500),
    within: screen
  )
  #expect(moved.maxX == screen.maxX)
  #expect(moved.minY == screen.minY)
  #expect(moved.width == initial.width)
  #expect(moved.height == initial.height)

  #expect(RegionGeometry.hitTestHandle(at: CGPoint(x: 200, y: 150), in: initial) == .topLeft)
  #expect(RegionGeometry.hitTestHandle(at: CGPoint(x: 500, y: 350), in: initial) == .bottomRight)
  #expect(RegionGeometry.hitTestHandle(at: CGPoint(x: 350, y: 250), in: initial) == nil)
}

@Test
func floatingToolbarAvoidsScreenEdgesForBottomAndFullscreenSelections() {
  let screen = CGRect(x: 0, y: 0, width: 1280, height: 800)
  var state = ToolbarState()
  state.setTool(.rect)
  let store = AnnotationStore()

  // Near bottom edge: bars should flip above the selection.
  let bottomSelection = CGRect(x: 300, y: 640, width: 420, height: 150)
  let bottomLayout = ToolbarLayout.compute(
    selection: bottomSelection,
    screenBounds: screen,
    state: state,
    store: store
  )
  #expect(bottomLayout.primaryFrame.maxY <= bottomSelection.minY)
  #expect(bottomLayout.primaryFrame.minY >= screen.minY)
  #expect(bottomLayout.secondaryFrame != nil)
  if let secondary = bottomLayout.secondaryFrame {
    #expect(secondary.minY >= screen.minY)
    #expect(secondary.maxY <= screen.maxY)
  }

  // Fullscreen selection: bars inset inside the viewport.
  let fullLayout = ToolbarLayout.compute(
    selection: screen,
    screenBounds: screen,
    state: state,
    store: store
  )
  #expect(screen.contains(fullLayout.primaryFrame))
  if let secondary = fullLayout.secondaryFrame {
    #expect(screen.contains(secondary))
  }

  // Primary bar horizontal padding is strictly symmetric around its items.
  if let first = fullLayout.primaryItems.first, let last = fullLayout.primaryItems.last {
    #expect(abs((first.frame.minX - fullLayout.primaryFrame.minX) - ToolbarLayout.barPaddingX) < 0.01)
    #expect(abs((fullLayout.primaryFrame.maxX - last.frame.maxX) - ToolbarLayout.barPaddingX) < 0.01)
  }
}

@Test
func windowTargetsFilterAndClipAcrossNegativeSecondaryDisplay() {
  let secondaryDisplay = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
  let ownPID: pid_t = 4242

  let entries: [RegionWindowTargets.Entry] = [
    // Own process: ignored.
    .init(ownerPID: ownPID, layer: 0, alpha: 1, bounds: CGRect(x: -1800, y: 100, width: 500, height: 400)),
    // Non-normal window layer (menu bar / overlay): ignored.
    .init(ownerPID: 100, layer: 25, alpha: 1, bounds: CGRect(x: -1920, y: 0, width: 1920, height: 32)),
    // Invisible window: ignored.
    .init(ownerPID: 101, layer: 0, alpha: 0, bounds: CGRect(x: -1700, y: 100, width: 400, height: 300)),
    // Frontmost valid window crossing left edge of secondary display.
    .init(ownerPID: 102, layer: 0, alpha: 1, bounds: CGRect(x: -2020, y: 120, width: 500, height: 400)),
    // Background valid window.
    .init(ownerPID: 103, layer: 0, alpha: 1, bounds: CGRect(x: -1800, y: 100, width: 1000, height: 700)),
  ]

  let resolved = RegionWindowTargets.resolve(
    entries: entries,
    displayBounds: secondaryDisplay,
    excludingPID: ownPID
  )
  #expect(resolved.count == 2)
  #expect(resolved[0] == CGRect(x: 0, y: 120, width: 400, height: 400))
  #expect(resolved[1] == CGRect(x: 120, y: 100, width: 1000, height: 700))

  // Frontmost window wins hit-test in overlap area.
  #expect(RegionWindowTargets.hitTest(at: CGPoint(x: 200, y: 200), in: resolved) == resolved[0])
  // Background window wins outside frontmost window.
  #expect(RegionWindowTargets.hitTest(at: CGPoint(x: 600, y: 200), in: resolved) == resolved[1])
}

@Test
func annotationStoreHandlesUndoRedoHitTestPriorityAndClearSpotlights() {
  var store = AnnotationStore()

  let spotlightID = store.add(.spotlight(rect: CGRect(x: 100, y: 100, width: 200, height: 150)))
  let rectID = store.add(
    .rect(rect: CGRect(x: 100, y: 100, width: 200, height: 150), color: .coral, width: .medium),
    selectNewItem: true
  )

  // Vector stroke takes hit-test precedence over Spotlight along the shared border.
  #expect(store.hitTestItem(at: CGPoint(x: 100, y: 150)) == rectID)
  // Interior away from the rect border hits the underlying Spotlight.
  #expect(store.hitTestItem(at: CGPoint(x: 200, y: 175)) == spotlightID)

  store.applyColorToSelected(.cerulean)
  #expect(store.selectedItem?.kind.color == .cerulean)

  let didUndoColor = store.undo()
  #expect(didUndoColor)
  #expect(store.selectedItem?.kind.color == .coral)
  let didRedoColor = store.redo()
  #expect(didRedoColor)
  #expect(store.selectedItem?.kind.color == .cerulean)

  let didClearSpotlights = store.clearSpotlights()
  #expect(didClearSpotlights)
  #expect(!store.hasSpotlights)
  #expect(store.items.count == 1)
  let didUndoClear = store.undo()
  #expect(didUndoClear)
  #expect(store.hasSpotlights)

  // Resizing an arrow endpoint onto its start point is rejected to avoid degenerate invisible arrows.
  let selection = CGRect(x: 0, y: 0, width: 400, height: 300)
  let arrow = AnnotationKind.arrow(
    start: CGPoint(x: 50, y: 50),
    end: CGPoint(x: 150, y: 50),
    color: .coral,
    width: .medium
  )
  let collapsed = AnnotationStore.resized(
    arrow,
    handle: .arrowEnd,
    to: CGPoint(x: 51, y: 50),
    within: selection
  )
  #expect(collapsed == arrow)
}

@Test
func lineDraftRequiresLengthAndHitsTheSegment() {
  let selection = CGRect(x: 0, y: 0, width: 400, height: 300)
  let short = AnnotationKind.line(
    start: CGPoint(x: 20, y: 20),
    end: CGPoint(x: 24, y: 20),
    color: .coral,
    width: .medium
  )
  #expect(!AnnotationStore.isValidDraft(short))

  let line = AnnotationKind.line(
    start: CGPoint(x: 40, y: 40),
    end: CGPoint(x: 140, y: 40),
    color: .coral,
    width: .medium
  )
  #expect(AnnotationStore.isValidDraft(line))

  var store = AnnotationStore()
  let id = store.add(line)
  #expect(store.hitTestItem(at: CGPoint(x: 90, y: 42)) == id)
  #expect(store.hitTestItem(at: CGPoint(x: 90, y: 80)) == nil)

  let collapsed = AnnotationStore.resized(
    line,
    handle: .arrowEnd,
    to: CGPoint(x: 42, y: 40),
    within: selection
  )
  #expect(collapsed == line)
}

@Test
func offscreenCompositorKeepsOverlappingSpotlightsBrightAndRendersVectorStrokes() throws {
  let selection = CaptureGeometry(
    coordinateSpace: "target-logical",
    x: 100,
    y: 50,
    width: 200,
    height: 100
  )

  // Create a 2x Retina solid white sRGB base image (400x200 px).
  let baseImage = try #require(makeSolidWhiteSRGBImage(width: 400, height: 200))

  // Empty annotation snapshot returns the exact same image untouched.
  let untouched = RegionRenderer.compositeAnnotations(
    onto: baseImage,
    selection: selection,
    annotations: .empty
  )
  #expect(untouched === baseImage)

  // Two overlapping Spotlights + one Coral rectangle in display-local logical coordinates.
  var store = AnnotationStore()
  store.setSpotlightDim(.standard) // 55% dim outside spotlights
  store.add(.spotlight(rect: CGRect(x: 120, y: 70, width: 60, height: 50)))
  store.add(.spotlight(rect: CGRect(x: 150, y: 70, width: 60, height: 50))) // overlaps [150..180, 70..120]
  store.add(.rect(rect: CGRect(x: 240, y: 70, width: 40, height: 40), color: .coral, width: .large))

  let composited = try #require(
    RegionRenderer.compositeAnnotations(
      onto: baseImage,
      selection: selection,
      annotations: store.snapshot
    )
  )

  let pixels = try #require(readRGBA8Pixels(from: composited))

  // 1. Overlapping Spotlight center: logical (165, 95) -> local (65, 45) -> 2x pixel (130, 90).
  // Must stay 100% white (no even-odd dark inversion or overlap seam).
  let overlapPixel = pixels.pixel(x: 130, y: 90)
  #expect(overlapPixel.r == 255)
  #expect(overlapPixel.g == 255)
  #expect(overlapPixel.b == 255)

  // 2. Dimmed area outside Spotlights: logical (105, 55) -> local (5, 5) -> 2x pixel (10, 10).
  // White dimmed by 55% black veil -> ~115.
  let dimmedPixel = pixels.pixel(x: 10, y: 10)
  #expect(dimmedPixel.r >= 105 && dimmedPixel.r <= 125)
  #expect(dimmedPixel.g >= 105 && dimmedPixel.g <= 125)
  #expect(dimmedPixel.b >= 105 && dimmedPixel.b <= 125)

  // 3. Coral rectangle top edge: logical (260, 70) -> local (160, 20) -> 2x pixel (320, 40).
  let strokePixel = pixels.pixel(x: 320, y: 40)
  #expect(strokePixel.r > 210)
  #expect(strokePixel.g < 120)
  #expect(strokePixel.b < 110)

  // 4. Out-of-bounds Spotlight alone must not dim the selection after resizing/translating away.
  var outsideStore = AnnotationStore()
  outsideStore.add(.spotlight(rect: CGRect(x: 500, y: 500, width: 60, height: 60)))
  let outsideComposited = try #require(
    RegionRenderer.compositeAnnotations(
      onto: baseImage,
      selection: selection,
      annotations: outsideStore.snapshot
    )
  )
  let outsidePixels = try #require(readRGBA8Pixels(from: outsideComposited))
  let centerPixel = outsidePixels.pixel(x: 200, y: 100)
  #expect(centerPixel.r == 255)
  #expect(centerPixel.g == 255)
  #expect(centerPixel.b == 255)
}

@Test
func overlayDrawTopHintAndSizeBadgeRenderWithoutCrashing() throws {
  let width = 800
  let height = 400
  let bounds = CGRect(x: 0, y: 0, width: width, height: height)

  func renderState(_ state: RegionRenderer.OverlayRenderState) throws -> RGBA8Buffer {
    let ctx = try #require(
      CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: RegionTheme.srgbColorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    )
    // Flip to match NativeRegionSelectionView coordinate space (+y down).
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: 1, y: -1)

    RegionRenderer.drawOverlayWithAppKitContext(in: ctx, state: state)

    let image = try #require(ctx.makeImage())
    return try #require(readRGBA8Pixels(from: image))
  }

  let emptyStore = AnnotationStore()
  let toolbarState = ToolbarState()

  // Hovered window top hint renders centered near y = 18.
  let hoverPixels = try renderState(
    .init(
      bounds: bounds,
      logicalSize: LogicalSize(width: 800, height: 400),
      pointer: CGPoint(x: 200, y: 200),
      hoveredWindow: CGRect(x: 100, y: 80, width: 320, height: 220),
      selection: nil,
      isSelectionReady: false,
      store: emptyStore,
      draftAnnotation: nil,
      textSession: nil,
      toolbarState: toolbarState,
      toolbarLayout: nil
    )
  )
  let topCenter = hoverPixels.pixel(x: 400, y: 28)
  #expect(topCenter.a > 0)

  // Invalid tiny selection renders segmented size + "Too small" badge.
  let invalidPixels = try renderState(
    .init(
      bounds: bounds,
      logicalSize: LogicalSize(width: 800, height: 400),
      pointer: nil,
      hoveredWindow: nil,
      selection: CGRect(x: 120, y: 120, width: 16, height: 12),
      isSelectionReady: false,
      store: emptyStore,
      draftAnnotation: nil,
      textSession: nil,
      toolbarState: toolbarState,
      toolbarLayout: nil
    )
  )
  let badgePixel = invalidPixels.pixel(x: 130, y: 100)
  #expect(badgePixel.a > 0)
}

@Test
func textPlacementKeepsAMinimumWrapInsideTheSelection() {
  let selection = CGRect(x: 0, y: 0, width: 400, height: 300)
  let nearEdge = RegionTextLayout.placement(at: CGPoint(x: 350, y: 40), within: selection)
  #expect(abs(nearEdge.origin.x - 280) < 0.01)
  #expect(abs(nearEdge.wrapWidth - 120) < 0.01)
  #expect(abs(nearEdge.origin.y - 40) < 0.01)

  let roomy = RegionTextLayout.placement(at: CGPoint(x: 40, y: 40), within: selection)
  #expect(abs(roomy.origin.x - 40) < 0.01)
  #expect(abs(roomy.wrapWidth - 360) < 0.01)

  let narrow = CGRect(x: 10, y: 0, width: 70, height: 40)
  let squeezed = RegionTextLayout.placement(at: CGPoint(x: 60, y: 12), within: narrow)
  #expect(abs(squeezed.origin.x - 10) < 0.01)
  #expect(abs(squeezed.wrapWidth - 70) < 0.01)
}

@Test
func textCommitIsOneUndoStepAndBlankTextIsDiscarded() {
  var store = AnnotationStore()
  let id = store.commitText(
    replacingID: nil,
    origin: CGPoint(x: 20, y: 30),
    wrapWidth: 180,
    string: "Hi",
    color: .coral,
    width: .medium
  )
  #expect(id != nil)
  #expect(store.canUndo)
  #expect(
    store.commitText(
      replacingID: id,
      origin: CGPoint(x: 20, y: 30),
      wrapWidth: 180,
      string: "Hi!",
      color: .coral,
      width: .medium
    ) == id
  )
  let restored = store.undo()
  #expect(restored)
  if case .text(_, _, let string, _, _) = store.items.first?.kind {
    #expect(string == "Hi")
  } else {
    Issue.record("expected the original text after one undo")
  }
  let cleared = store.undo()
  #expect(cleared)
  #expect(store.items.isEmpty)

  var blank = AnnotationStore()
  #expect(
    blank.commitText(
      replacingID: nil,
      origin: .zero,
      wrapWidth: 120,
      string: " \n\t",
      color: .chalk,
      width: .small
    ) == nil
  )
  #expect(!blank.canUndo)

  var session = TextSession.beginning(
    at: CGPoint(x: 12, y: 12),
    within: CGRect(x: 0, y: 0, width: 400, height: 200),
    color: .cerulean,
    size: .medium
  )
  session.insert("ni")
  session.revertToBaseline()
  #expect(session.text.isEmpty)
  #expect(!blank.canUndo)
}

@Test
func textMarkedCompositionBecomesTheCommittedString() {
  var session = TextSession.beginning(
    at: CGPoint(x: 16, y: 16),
    within: CGRect(x: 0, y: 0, width: 320, height: 200),
    color: .charcoal,
    size: .large
  )
  session.setMarked("ni", selectionInMarked: NSRange(location: 2, length: 0), replacement: TextSession.notFound)
  #expect(session.text == "ni")
  #expect(session.hasMarkedText)
  session.insert("你", replacement: TextSession.notFound)
  #expect(session.text == "你")
  #expect(!session.hasMarkedText)
}

@Test
func textTranslationKeepsWrapWidthAndStaysInsideTheSelection() {
  let kind = AnnotationKind.text(
    origin: CGPoint(x: 10, y: 10),
    wrapWidth: 200,
    string: "Hi",
    color: .coral,
    width: .medium
  )
  let selection = CGRect(x: 0, y: 0, width: 80, height: 80)
  let moved = AnnotationStore.translated(kind, by: CGPoint(x: 5000, y: 0), within: selection)
  guard case .text(let origin, let wrapWidth, _, _, _) = moved else {
    Issue.record("expected text")
    return
  }
  #expect(wrapWidth == 200)
  let box = moved.boundingBox()
  #expect(box.maxX <= selection.maxX + 0.01)
  #expect(origin.x >= selection.minX - 0.01)
  #expect(box.minX >= selection.minX - 0.01)
}

@Test
func textHitTestingUsesTheLaidOutBounds() {
  var store = AnnotationStore()
  let id = store.commitText(
    replacingID: nil,
    origin: CGPoint(x: 30, y: 30),
    wrapWidth: 180,
    string: "Hello",
    color: .coral,
    width: .large
  )
  #expect(store.hitTestItem(at: CGPoint(x: 36, y: 40)) == id)
  #expect(store.hitTestItem(at: CGPoint(x: 36, y: 220)) == nil)
}

@Test
func textDrawsUprightAndCompositesOntoTheExportImage() {
  let width = 180
  let height = 90
  guard let ctx = CGContext(
    data: nil,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: width * 4,
    space: RegionTheme.srgbColorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
  ) else {
    Issue.record("context")
    return
  }
  ctx.setFillColor(RegionTheme.rgba(1, 1, 1, alpha: 1))
  ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
  ctx.translateBy(x: 0, y: CGFloat(height))
  ctx.scaleBy(x: 1, y: -1)
  RegionTextLayout.draw(
    text: "T",
    origin: CGPoint(x: 8, y: 8),
    wrapWidth: 80,
    size: .large,
    color: RegionTheme.rgba(0, 0, 0, alpha: 1),
    marked: nil,
    selection: nil,
    showCaret: false,
    in: ctx
  )
  guard let image = ctx.makeImage(), let pixels = readRGBA8Pixels(from: image) else {
    Issue.record("pixels")
    return
  }
  let rowInk = (0..<pixels.height).map { row in
    inkCount(pixels, x: 8, y: row, width: 48, height: 1)
  }
  let inkRows = rowInk.enumerated().filter { $0.element > 2 }
  let first = inkRows.first?.element ?? 0
  let last = inkRows.last?.element ?? 0
  #expect(first > last)
  #expect(first > 4)

  guard let base = makeSolidWhiteSRGBImage(width: 80, height: 40) else {
    Issue.record("base")
    return
  }
  var store = AnnotationStore()
  _ = store.commitText(
    replacingID: nil,
    origin: CGPoint(x: 4, y: 4),
    wrapWidth: 70,
    string: "字",
    color: .charcoal,
    width: .large
  )
  let composited = RegionRenderer.compositeAnnotations(
    onto: base,
    selection: CaptureGeometry(coordinateSpace: "display", x: 0, y: 0, width: 80, height: 40),
    annotations: store.snapshot
  )
  guard let composited, let exported = readRGBA8Pixels(from: composited) else {
    Issue.record("export")
    return
  }
  var changed = 0
  for y in 0..<exported.height {
    for x in 0..<exported.width {
      let pixel = exported.pixel(x: x, y: y)
      if pixel.r < 250 || pixel.g < 250 || pixel.b < 250 {
        changed += 1
      }
    }
  }
  #expect(changed > 8)
}

@Test
func textToolIsOnTheToolbarAfterFreehand() {
  var state = ToolbarState()
  state.setTool(.text)
  let layout = ToolbarLayout.compute(
    selection: CGRect(x: 40, y: 40, width: 800, height: 400),
    screenBounds: CGRect(x: 0, y: 0, width: 1440, height: 900),
    state: state,
    store: AnnotationStore()
  )
  let tools = layout.primaryItems.compactMap { item -> AnnotationTool? in
    if case .tool(let tool) = item.hit { return tool }
    return nil
  }
  #expect(tools == [.rect, .spotlight, .line, .arrow, .freehand, .text])
  #expect(layout.secondaryFrame != nil)
}

private func inkCount(_ pixels: RGBA8Buffer, x: Int, y: Int, width: Int, height: Int) -> Int {
  var count = 0
  for row in y..<(y + height) {
    for column in x..<(x + width) {
      guard row >= 0, column >= 0, row < pixels.height, column < pixels.width else { continue }
      let pixel = pixels.pixel(x: column, y: row)
      if pixel.r < 250 || pixel.g < 250 || pixel.b < 250 {
        count += 1
      }
    }
  }
  return count
}

// MARK: - Pixel Test Helpers

private struct RGBA8Buffer {
  let width: Int
  let height: Int
  let bytes: [UInt8]

  func pixel(x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
    let offset = (y * width + x) * 4
    return (bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3])
  }
}

private func makeSolidWhiteSRGBImage(width: Int, height: Int) -> CGImage? {
  guard let ctx = CGContext(
    data: nil,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: width * 4,
    space: RegionTheme.srgbColorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
  ) else { return nil }
  ctx.setFillColor(RegionTheme.rgba(1, 1, 1, alpha: 1))
  ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
  return ctx.makeImage()
}

private func readRGBA8Pixels(from image: CGImage) -> RGBA8Buffer? {
  let width = image.width
  let height = image.height
  var bytes = [UInt8](repeating: 0, count: width * height * 4)
  let ok = bytes.withUnsafeMutableBytes { ptr -> Bool in
    guard let base = ptr.baseAddress,
      let ctx = CGContext(
        data: base,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: RegionTheme.srgbColorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    else { return false }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return true
  }
  return ok ? RGBA8Buffer(width: width, height: height, bytes: bytes) : nil
}
