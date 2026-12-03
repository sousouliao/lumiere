import AppKit
import CoreGraphics

/// Shared CoreGraphics renderer used by both the live interactive overlay and the
/// offscreen sRGB export pipeline so preview and saved PNG match identically.
enum RegionRenderer {
  struct OverlayRenderState {
    let bounds: CGRect
    let logicalSize: LogicalSize
    let pointer: CGPoint?
    let hoveredWindow: CGRect?
    let selection: CGRect?
    let isSelectionReady: Bool
    let store: AnnotationStore
    let draftAnnotation: AnnotationKind?
    let toolbarState: ToolbarState
    let toolbarLayout: ToolbarLayout?
  }

  // MARK: - Live Overlay Rendering

  static func drawOverlay(in ctx: CGContext, state: OverlayRenderState) {
    if let selection = state.selection, selection.width > 0, selection.height > 0 {
      drawOuterDim(in: ctx, bounds: state.bounds, cutout: selection)

      // Annotations and Spotlights live strictly inside the selection rectangle.
      var renderItems = state.store.items
      if let draft = state.draftAnnotation {
        renderItems.append(AnnotationItem(id: 0, kind: draft))
      }
      drawAnnotations(
        in: ctx,
        selection: selection,
        items: renderItems,
        spotlightDim: state.store.spotlightDim,
        selectedID: state.isSelectionReady ? state.store.selectedID : nil,
        isExport: false
      )

      drawSelectionFrame(
        in: ctx,
        selection: selection,
        isValid: RegionGeometry.isValidSelection(selection, within: state.bounds),
        showHandles: state.isSelectionReady && state.toolbarState.tool == .select && state.store.selectedID == nil
      )

      drawSizeBadge(
        in: ctx,
        rect: selection,
        bounds: state.bounds,
        logicalSize: state.logicalSize,
        isValid: RegionGeometry.isValidSelection(selection, within: state.bounds)
      )

      if let layout = state.toolbarLayout, state.isSelectionReady {
        ToolbarRenderer.draw(
          in: ctx,
          layout: layout,
          state: state.toolbarState,
          store: state.store
        )
      }
    } else {
      // Unselected browsing state stays undimmed (v0.9.0+ / v0.10.0 contract).
      if let hoveredWindow = state.hoveredWindow {
        drawWindowSnapPreview(
          in: ctx,
          windowRect: hoveredWindow,
          bounds: state.bounds,
          logicalSize: state.logicalSize
        )
      }
      if let pointer = state.pointer {
        drawCrosshair(in: ctx, at: pointer, bounds: state.bounds)
      }
      drawTopHint(
        state.hoveredWindow != nil
          ? "Click to lock window · Drag to select · Esc cancels"
          : "Drag to select · Esc cancels",
        in: ctx,
        bounds: state.bounds
      )
    }
  }

  // MARK: - Shared Annotation Rendering (Preview + Export)

  static func drawAnnotations(
    in ctx: CGContext,
    selection: CGRect,
    items: [AnnotationItem],
    spotlightDim: SpotlightDim,
    selectedID: UInt64?,
    isExport: Bool
  ) {
    guard !items.isEmpty else { return }

    ctx.saveGState()
    ctx.clip(to: selection)

    // 1. Render Spotlights beneath all vector strokes using a transparency layer + `.clear`
    //    punch-out so `Selection \ Union(Spotlights)` keeps lit cutouts at 100% brightness
    //    with zero double-dimming along overlapping Spotlight edges. Ignore Spotlights that
    //    no longer intersect the active selection after selection translation or resizing.
    let spotlights: [CGRect] = items.compactMap { item in
      guard case .spotlight(let rect) = item.kind else { return nil }
      let visible = rect.intersection(selection)
      return (!visible.isNull && !visible.isEmpty) ? rect : nil
    }

    if !spotlights.isEmpty {
      ctx.saveGState()
      ctx.beginTransparencyLayer(in: selection, auxiliaryInfo: nil)
      ctx.setFillColor(RegionTheme.rgba(0, 0, 0, alpha: spotlightDim.alpha))
      ctx.fill(selection)
      ctx.setBlendMode(.clear)
      for rect in spotlights {
        ctx.fill(rect)
      }
      ctx.endTransparencyLayer()
      ctx.restoreGState()

      if !isExport {
        ctx.saveGState()
        ctx.setStrokeColor(RegionTheme.spotlightGuide)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        for rect in spotlights {
          ctx.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
        }
        ctx.restoreGState()
      }
    }

    // 2. Render vector strokes in creation order above Spotlights.
    for item in items {
      drawVectorAnnotation(in: ctx, kind: item.kind)
    }

    // 3. Render selection handles for the currently selected annotation (preview only).
    if !isExport, let selectedID, let selected = items.first(where: { $0.id == selectedID }) {
      drawSelectedAnnotationChrome(in: ctx, kind: selected.kind)
    }

    ctx.restoreGState()
  }

  // MARK: - Offscreen sRGB Export Compositor

  /// Stage 2 of ADR 0023: composites Spotlight cutouts and vector annotations onto the
  /// already-converted sRGB Visual Match `CGImage` before PNG encoding.
  static func compositeAnnotations(
    onto baseImage: CGImage,
    selection: CaptureGeometry,
    annotations: RegionAnnotationSnapshot
  ) -> CGImage? {
    guard !annotations.isEmpty else { return baseImage }

    let width = baseImage.width
    let height = baseImage.height
    guard width > 0, height > 0, selection.width > 0, selection.height > 0 else {
      return baseImage
    }

    guard let ctx = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: RegionTheme.srgbColorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
      return nil
    }

    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // Draw the immutable sRGB Visual Match base pixels.
    ctx.draw(baseImage, in: CGRect(x: 0, y: 0, width: width, height: height))

    // Transform from display-local flipped logical coordinates into the cropped image pixel grid.
    let selectionRect = CGRect(
      x: selection.x,
      y: selection.y,
      width: selection.width,
      height: selection.height
    )
    let scaleX = CGFloat(width) / CGFloat(selection.width)
    let scaleY = CGFloat(height) / CGFloat(selection.height)

    ctx.saveGState()
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: scaleX, y: -scaleY)
    ctx.translateBy(x: -selectionRect.minX, y: -selectionRect.minY)

    drawAnnotations(
      in: ctx,
      selection: selectionRect,
      items: annotations.items,
      spotlightDim: annotations.spotlightDim,
      selectedID: nil,
      isExport: true
    )

    ctx.restoreGState()
    return ctx.makeImage()
  }

  // MARK: - Private Drawing Primitives

  private static func drawOuterDim(in ctx: CGContext, bounds: CGRect, cutout: CGRect) {
    ctx.saveGState()
    ctx.setFillColor(RegionTheme.outerDim)
    ctx.fill(CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: max(0, cutout.minY - bounds.minY)))
    ctx.fill(CGRect(x: bounds.minX, y: cutout.maxY, width: bounds.width, height: max(0, bounds.maxY - cutout.maxY)))
    ctx.fill(CGRect(x: bounds.minX, y: cutout.minY, width: max(0, cutout.minX - bounds.minX), height: cutout.height))
    ctx.fill(CGRect(x: cutout.maxX, y: cutout.minY, width: max(0, bounds.maxX - cutout.maxX), height: cutout.height))
    ctx.restoreGState()
  }

  private static func drawSelectionFrame(
    in ctx: CGContext,
    selection: CGRect,
    isValid: Bool,
    showHandles: Bool
  ) {
    ctx.saveGState()
    let borderColor = isValid ? RegionTheme.accentBase : RegionTheme.caution
    ctx.setStrokeColor(borderColor)
    ctx.setLineWidth(1.5)
    ctx.stroke(selection.insetBy(dx: 0.75, dy: 0.75))

    if showHandles {
      let size = RegionTheme.handleVisualSize
      let half = size * 0.5
      for handle in SelectionHandle.allCases {
        let center = handle.center(in: selection)
        let box = CGRect(x: center.x - half, y: center.y - half, width: size, height: size)
        ctx.setFillColor(RegionTheme.handleFill)
        ctx.fill(box)
        ctx.setStrokeColor(RegionTheme.accentBase)
        ctx.setLineWidth(1.25)
        ctx.stroke(box)
      }
    }
    ctx.restoreGState()
  }

  private static func drawWindowSnapPreview(
    in ctx: CGContext,
    windowRect: CGRect,
    bounds: CGRect,
    logicalSize: LogicalSize
  ) {
    ctx.saveGState()
    ctx.setStrokeColor(RegionTheme.accentBase)
    ctx.setLineWidth(2)
    ctx.stroke(windowRect.insetBy(dx: 1, dy: 1))
    ctx.restoreGState()

    drawSizeBadge(
      in: ctx,
      rect: windowRect,
      bounds: bounds,
      logicalSize: logicalSize,
      isValid: true
    )
  }

  private static func drawCrosshair(in ctx: CGContext, at pointer: CGPoint, bounds: CGRect) {
    ctx.saveGState()
    ctx.setStrokeColor(RegionTheme.crosshair)
    ctx.setLineWidth(0.75)
    ctx.move(to: CGPoint(x: pointer.x, y: bounds.minY))
    ctx.addLine(to: CGPoint(x: pointer.x, y: bounds.maxY))
    ctx.move(to: CGPoint(x: bounds.minX, y: pointer.y))
    ctx.addLine(to: CGPoint(x: bounds.maxX, y: pointer.y))
    ctx.strokePath()
    ctx.restoreGState()
  }

  private static func drawVectorAnnotation(in ctx: CGContext, kind: AnnotationKind) {
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    switch kind {
    case .rect(let rect, let color, let width):
      ctx.setStrokeColor(color.cgColor)
      ctx.setLineWidth(width.points)
      ctx.stroke(rect)

    case .spotlight:
      break

    case .arrow(let start, let end, let color, let width):
      let dx = end.x - start.x
      let dy = end.y - start.y
      let length = hypot(dx, dy)
      guard length > 0.5 else { break }

      let ux = dx / length
      let uy = dy / length
      let headLength = max(12, width.points * 4.0)
      let headHalfWidth = max(6.5, width.points * 2.1)
      let shaftEnd = CGPoint(
        x: end.x - ux * min(headLength * 0.72, length),
        y: end.y - uy * min(headLength * 0.72, length)
      )

      ctx.setStrokeColor(color.cgColor)
      ctx.setLineWidth(width.points)
      ctx.move(to: start)
      ctx.addLine(to: shaftEnd)
      ctx.strokePath()

      let baseCenter = CGPoint(x: end.x - ux * headLength, y: end.y - uy * headLength)
      let perpX = -uy
      let perpY = ux
      let leftWing = CGPoint(x: baseCenter.x + perpX * headHalfWidth, y: baseCenter.y + perpY * headHalfWidth)
      let rightWing = CGPoint(x: baseCenter.x - perpX * headHalfWidth, y: baseCenter.y - perpY * headHalfWidth)

      ctx.setFillColor(color.cgColor)
      ctx.beginPath()
      ctx.move(to: end)
      ctx.addLine(to: leftWing)
      ctx.addLine(to: rightWing)
      ctx.closePath()
      ctx.fillPath()

    case .freehand(let points, let color, let width):
      guard points.count >= 2 else { break }
      ctx.setStrokeColor(color.cgColor)
      ctx.setLineWidth(width.points)
      ctx.move(to: points[0])
      for pt in points.dropFirst() {
        ctx.addLine(to: pt)
      }
      ctx.strokePath()
    }

    ctx.restoreGState()
  }

  private static func drawSelectedAnnotationChrome(in ctx: CGContext, kind: AnnotationKind) {
    ctx.saveGState()
    let handleSize: CGFloat = 7

    switch kind {
    case .rect(let rect, _, _), .spotlight(let rect):
      ctx.setStrokeColor(RegionTheme.accentBase)
      ctx.setLineWidth(1)
      ctx.setLineDash(phase: 0, lengths: [4, 3])
      ctx.stroke(rect.insetBy(dx: -3, dy: -3))
      ctx.setLineDash(phase: 0, lengths: [])

      for handle in SelectionHandle.allCases {
        drawCircularHandle(in: ctx, at: handle.center(in: rect), size: handleSize)
      }

    case .arrow(let start, let end, _, _):
      drawCircularHandle(in: ctx, at: start, size: handleSize)
      drawCircularHandle(in: ctx, at: end, size: handleSize)

    case .freehand:
      let box = kind.boundingBox().insetBy(dx: -4, dy: -4)
      ctx.setStrokeColor(RegionTheme.accentBase)
      ctx.setLineWidth(1)
      ctx.setLineDash(phase: 0, lengths: [4, 3])
      ctx.stroke(box)
    }

    ctx.restoreGState()
  }

  private static func drawCircularHandle(in ctx: CGContext, at center: CGPoint, size: CGFloat) {
    let half = size * 0.5
    let box = CGRect(x: center.x - half, y: center.y - half, width: size, height: size)
    ctx.setFillColor(RegionTheme.handleFill)
    ctx.fillEllipse(in: box)
    ctx.setStrokeColor(RegionTheme.accentBase)
    ctx.setLineWidth(1.25)
    ctx.strokeEllipse(in: box)
  }

  private static func drawSizeBadge(
    in ctx: CGContext,
    rect: CGRect,
    bounds: CGRect,
    logicalSize: LogicalSize,
    isValid: Bool
  ) {
    guard bounds.width > 0, bounds.height > 0 else { return }
    let w = Int((rect.width * logicalSize.width / bounds.width).rounded())
    let h = Int((rect.height * logicalSize.height / bounds.height).rounded())
    let label = "\(w) × \(h)" as NSString

    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
      .foregroundColor: RegionTheme.nsColor(isValid ? RegionTheme.textPrimary : RegionTheme.caution),
    ]
    let textSize = label.size(withAttributes: attributes)
    let padX: CGFloat = 8
    let padY: CGFloat = 4
    let pillWidth = textSize.width + padX * 2
    let pillHeight = textSize.height + padY * 2

    let preferredX = min(max(rect.minX, bounds.minX + 8), bounds.maxX - pillWidth - 8)
    let preferredY: CGFloat
    if rect.minY - pillHeight - 8 >= bounds.minY + 8 {
      preferredY = rect.minY - pillHeight - 8
    } else if rect.maxY + 8 + pillHeight <= bounds.maxY - 8 {
      preferredY = rect.maxY + 8
    } else {
      preferredY = rect.minY + 8
    }

    let pillRect = CGRect(x: preferredX, y: preferredY, width: pillWidth, height: pillHeight)
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: pillRect, cornerWidth: 6, cornerHeight: 6, transform: nil))
    ctx.setFillColor(RegionTheme.badgeBackground)
    ctx.fillPath()
    ctx.addPath(CGPath(roundedRect: pillRect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 5.5, cornerHeight: 5.5, transform: nil))
    ctx.setStrokeColor(RegionTheme.borderDefault)
    ctx.setLineWidth(1)
    ctx.strokePath()
    ctx.restoreGState()

    label.draw(at: CGPoint(x: pillRect.minX + padX, y: pillRect.minY + padY), withAttributes: attributes)
  }

  private static func drawTopHint(_ text: String, in ctx: CGContext, bounds: CGRect) {
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 12, weight: .medium),
      .foregroundColor: RegionTheme.nsColor(RegionTheme.textPrimary),
    ]
    let nsText = text as NSString
    let textSize = nsText.size(withAttributes: attributes)
    let padX: CGFloat = 12
    let padY: CGFloat = 6
    let pillRect = CGRect(
      x: bounds.midX - (textSize.width + padX * 2) * 0.5,
      y: bounds.minY + 18,
      width: textSize.width + padX * 2,
      height: textSize.height + padY * 2
    )

    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: pillRect, cornerWidth: 8, cornerHeight: 8, transform: nil))
    ctx.setFillColor(RegionTheme.badgeBackground)
    ctx.fillPath()
    ctx.addPath(CGPath(roundedRect: pillRect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 7.5, cornerHeight: 7.5, transform: nil))
    ctx.setStrokeColor(RegionTheme.borderDefault)
    ctx.setLineWidth(1)
    ctx.strokePath()
    ctx.restoreGState()

    nsText.draw(at: CGPoint(x: pillRect.minX + padX, y: pillRect.minY + padY), withAttributes: attributes)
  }
}
