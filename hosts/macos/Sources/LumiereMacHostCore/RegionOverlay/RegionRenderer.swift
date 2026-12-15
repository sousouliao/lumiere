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
    let textSession: TextSession?
    let toolbarState: ToolbarState
    let toolbarLayout: ToolbarLayout?
  }

  // MARK: - Live Overlay Rendering

  static func drawOverlayWithAppKitContext(in ctx: CGContext, state: OverlayRenderState) {
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
    drawOverlay(in: ctx, state: state)
    NSGraphicsContext.restoreGraphicsState()
  }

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
        isExport: false,
        preview: state.textSession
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
      let hintSegments: [PillSegment] = state.hoveredWindow != nil
        ? [
          .text("Click to lock window", color: RegionTheme.textPrimary),
          .text("Drag to select", color: RegionTheme.textPrimary),
          .keyShortcut(key: "Esc", label: "Cancel"),
        ]
        : [
          .text("Drag to select", color: RegionTheme.textPrimary),
          .keyShortcut(key: "Esc", label: "Cancel"),
        ]
      drawTopHint(hintSegments, in: ctx, bounds: state.bounds)
    }
  }

  // MARK: - Shared Annotation Rendering (Preview + Export)

  static func drawAnnotations(
    in ctx: CGContext,
    selection: CGRect,
    items: [AnnotationItem],
    spotlightDim: SpotlightDim,
    selectedID: UInt64?,
    isExport: Bool,
    preview: TextSession? = nil
  ) {
    guard !items.isEmpty || preview != nil else { return }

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

    // 2. Vector strokes, then committed text, then the open editing session.
    for item in items where item.id != preview?.replacingID && !item.kind.isText {
      drawVectorAnnotation(in: ctx, kind: item.kind)
    }
    for item in items where item.id != preview?.replacingID && item.kind.isText {
      RegionTextLayout.draw(item.kind, in: ctx, showCaret: false)
    }
    if let preview, !isExport {
      RegionTextLayout.draw(preview, in: ctx)
    }

    // 3. Render selection handles for the currently selected annotation (preview only).
    if !isExport,
      let selectedID,
      selectedID != preview?.replacingID,
      let selected = items.first(where: { $0.id == selectedID })
    {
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

    case .line(let start, let end, let color, let width):
      guard hypot(end.x - start.x, end.y - start.y) > 0.5 else { break }
      ctx.setStrokeColor(color.cgColor)
      ctx.setLineWidth(width.points)
      ctx.move(to: start)
      ctx.addLine(to: end)
      ctx.strokePath()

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

    case .text:
      break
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

    case .line(let start, let end, _, _), .arrow(let start, let end, _, _):
      drawCircularHandle(in: ctx, at: start, size: handleSize)
      drawCircularHandle(in: ctx, at: end, size: handleSize)

    case .freehand, .text:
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

  private enum PillSegment {
    case text(String, color: CGColor)
    case keyShortcut(key: String, label: String)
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
    let tone = isValid ? RegionTheme.textPrimary : RegionTheme.caution
    var segments: [PillSegment] = [.text("\(w) × \(h)", color: tone)]
    if !isValid {
      segments.append(.text("Too small", color: tone))
    }

    let pill = measurePill(
      segments: segments,
      font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
      padX: 8,
      padY: 4,
      dividerGap: 8
    )

    let preferredX = min(max(rect.minX, bounds.minX + 8), bounds.maxX - pill.size.width - 8)
    let preferredY: CGFloat
    if rect.minY - pill.size.height - 8 >= bounds.minY + 8 {
      preferredY = rect.minY - pill.size.height - 8
    } else if rect.maxY + 8 + pill.size.height <= bounds.maxY - 8 {
      preferredY = rect.maxY + 8
    } else {
      preferredY = rect.minY + 8
    }

    drawMeasuredPill(
      pill,
      in: ctx,
      frame: CGRect(origin: CGPoint(x: preferredX, y: preferredY), size: pill.size),
      radius: 6,
      dividerInsetY: 5
    )
  }

  private static func drawTopHint(_ segments: [PillSegment], in ctx: CGContext, bounds: CGRect) {
    let pill = measurePill(
      segments: segments,
      font: NSFont.systemFont(ofSize: 12, weight: .medium),
      padX: 12,
      padY: 6,
      dividerGap: 10
    )
    let frame = CGRect(
      x: bounds.midX - pill.size.width * 0.5,
      y: bounds.minY + 18,
      width: pill.size.width,
      height: pill.size.height
    )
    drawMeasuredPill(pill, in: ctx, frame: frame, radius: 8, dividerInsetY: 6)
  }

  private enum MeasuredPillItem {
    case text(NSString, [NSAttributedString.Key: Any], CGSize)
    case keyShortcut(
      key: NSString,
      keyAttrs: [NSAttributedString.Key: Any],
      keySize: CGSize,
      capSize: CGSize,
      label: NSString,
      labelAttrs: [NSAttributedString.Key: Any],
      labelSize: CGSize,
      gap: CGFloat
    )

    var width: CGFloat {
      switch self {
      case .text(_, _, let size):
        return ceil(size.width)
      case .keyShortcut(_, _, _, let capSize, _, _, let labelSize, let gap):
        return capSize.width + gap + ceil(labelSize.width)
      }
    }

    var height: CGFloat {
      switch self {
      case .text(_, _, let size):
        return ceil(size.height)
      case .keyShortcut(_, _, _, let capSize, _, _, let labelSize, _):
        return max(capSize.height, ceil(labelSize.height))
      }
    }
  }

  private struct MeasuredPill {
    let items: [MeasuredPillItem]
    let size: CGSize
    let padX: CGFloat
    let dividerGap: CGFloat
  }

  private static func measurePill(
    segments: [PillSegment],
    font: NSFont,
    padX: CGFloat,
    padY: CGFloat,
    dividerGap: CGFloat
  ) -> MeasuredPill {
    let keyFont = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
    var items: [MeasuredPillItem] = []
    var contentWidth: CGFloat = 0
    var contentHeight: CGFloat = 0

    for (index, segment) in segments.enumerated() {
      if index > 0 {
        contentWidth += dividerGap * 2 + 1
      }
      let item: MeasuredPillItem
      switch segment {
      case .text(let string, let color):
        let nsString = string as NSString
        let attrs: [NSAttributedString.Key: Any] = [
          .font: font,
          .foregroundColor: RegionTheme.nsColor(color),
        ]
        let size = nsString.size(withAttributes: attrs)
        item = .text(nsString, attrs, size)

      case .keyShortcut(let key, let label):
        let nsKey = key as NSString
        let keyAttrs: [NSAttributedString.Key: Any] = [
          .font: keyFont,
          .foregroundColor: RegionTheme.nsColor(RegionTheme.textPrimary),
        ]
        let keySize = nsKey.size(withAttributes: keyAttrs)
        let capSize = CGSize(width: ceil(keySize.width) + 10, height: ceil(keySize.height) + 4)

        let nsLabel = label as NSString
        let labelAttrs: [NSAttributedString.Key: Any] = [
          .font: font,
          .foregroundColor: RegionTheme.nsColor(RegionTheme.textSecondary),
        ]
        let labelSize = nsLabel.size(withAttributes: labelAttrs)
        item = .keyShortcut(
          key: nsKey,
          keyAttrs: keyAttrs,
          keySize: keySize,
          capSize: capSize,
          label: nsLabel,
          labelAttrs: labelAttrs,
          labelSize: labelSize,
          gap: 6
        )
      }
      items.append(item)
      contentWidth += item.width
      contentHeight = max(contentHeight, item.height)
    }

    return MeasuredPill(
      items: items,
      size: CGSize(width: contentWidth + padX * 2, height: contentHeight + padY * 2),
      padX: padX,
      dividerGap: dividerGap
    )
  }

  private static func drawMeasuredPill(
    _ pill: MeasuredPill,
    in ctx: CGContext,
    frame: CGRect,
    radius: CGFloat,
    dividerInsetY: CGFloat
  ) {
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.setFillColor(RegionTheme.badgeBackground)
    ctx.fillPath()
    ctx.addPath(
      CGPath(
        roundedRect: frame.insetBy(dx: 0.5, dy: 0.5),
        cornerWidth: max(0, radius - 0.5),
        cornerHeight: max(0, radius - 0.5),
        transform: nil
      )
    )
    ctx.setStrokeColor(RegionTheme.borderDefault)
    ctx.setLineWidth(1)
    ctx.strokePath()
    ctx.restoreGState()

    var cursorX = frame.minX + pill.padX
    let midY = frame.midY

    for (index, item) in pill.items.enumerated() {
      if index > 0 {
        let dividerX = floor(cursorX + pill.dividerGap) + 0.5
        ctx.saveGState()
        ctx.setStrokeColor(RegionTheme.borderDefault)
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: dividerX, y: frame.minY + dividerInsetY))
        ctx.addLine(to: CGPoint(x: dividerX, y: frame.maxY - dividerInsetY))
        ctx.strokePath()
        ctx.restoreGState()
        cursorX += pill.dividerGap * 2 + 1
      }

      switch item {
      case .text(let nsString, let attrs, let size):
        nsString.draw(
          at: CGPoint(x: cursorX, y: midY - size.height * 0.5),
          withAttributes: attrs
        )

      case .keyShortcut(let key, let keyAttrs, let keySize, let capSize, let label, let labelAttrs, let labelSize, let gap):
        let capRect = CGRect(
          x: cursorX,
          y: midY - capSize.height * 0.5,
          width: capSize.width,
          height: capSize.height
        )
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: capRect, cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.setFillColor(RegionTheme.subbarBackground)
        ctx.fillPath()
        ctx.addPath(
          CGPath(
            roundedRect: capRect.insetBy(dx: 0.5, dy: 0.5),
            cornerWidth: 3.5,
            cornerHeight: 3.5,
            transform: nil
          )
        )
        ctx.setStrokeColor(RegionTheme.borderDefault)
        ctx.setLineWidth(1)
        ctx.strokePath()
        ctx.restoreGState()

        key.draw(
          at: CGPoint(x: capRect.minX + (capSize.width - keySize.width) * 0.5, y: midY - keySize.height * 0.5),
          withAttributes: keyAttrs
        )
        label.draw(
          at: CGPoint(x: capRect.maxX + gap, y: midY - labelSize.height * 0.5),
          withAttributes: labelAttrs
        )
      }

      cursorX += item.width
    }
  }
}
