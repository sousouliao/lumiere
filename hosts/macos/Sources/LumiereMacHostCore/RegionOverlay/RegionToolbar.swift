import AppKit
import CoreGraphics

/// Interactive targets inside the floating annotation toolbar and secondary attribute bar.
enum ToolbarHit: Equatable, Sendable {
  case tool(AnnotationTool)
  case attributeToggle
  case undo
  case redo
  case cancel
  case confirm
  case colorSwatch(InkColor)
  case strokeWidth(AnnotationStrokeWidth)
  case spotlightDim(SpotlightDim)
  case clearSpotlights
  case barBody
}

enum ToolbarSubbarMode: Equatable, Sendable {
  case stroke
  case spotlight
}

struct ToolbarState: Equatable, Sendable {
  var tool: AnnotationTool = .select
  var color: InkColor = .coral
  var width: AnnotationStrokeWidth = .medium
  var subbarOpen: Bool = false
  var hovered: ToolbarHit?
  var pressed: ToolbarHit?

  mutating func reset() {
    self = ToolbarState()
  }

  mutating func setTool(_ next: AnnotationTool) {
    if tool == next && next != .select {
      tool = .select
      subbarOpen = false
    } else {
      tool = next
      subbarOpen = next != .select
    }
  }

  func isSpotlightContext(store: AnnotationStore) -> Bool {
    tool == .spotlight || (tool == .select && store.selectedItem?.kind.isSpotlight == true)
  }

  func isTextContext(store: AnnotationStore) -> Bool {
    tool == .text || (tool == .select && store.selectedItem?.kind.isText == true)
  }

  func subbarMode(store: AnnotationStore) -> ToolbarSubbarMode? {
    guard subbarOpen else { return nil }
    return isSpotlightContext(store: store) ? .spotlight : .stroke
  }

  func activeColor(store: AnnotationStore) -> InkColor {
    if tool == .select, let selectedColor = store.selectedItem?.kind.color {
      return selectedColor
    }
    return color
  }

  func activeWidth(store: AnnotationStore) -> AnnotationStrokeWidth {
    if tool == .select, let selectedWidth = store.selectedItem?.kind.strokeWidth {
      return selectedWidth
    }
    return width
  }
}

/// Precomputed layout rectangles for the primary toolbar and optional secondary bar,
/// shared identically by hit-testing and CoreGraphics rendering.
struct ToolbarLayout: Equatable, Sendable {
  struct ItemRect: Equatable, Sendable {
    let hit: ToolbarHit
    let frame: CGRect
  }

  static let primaryHeight: CGFloat = 40
  static let subbarHeight: CGFloat = 36
  static let iconButtonSize: CGFloat = 30
  static let barPaddingX: CGFloat = 6
  static let itemGap: CGFloat = 4
  static let dividerWidth: CGFloat = 9

  let primaryFrame: CGRect
  let secondaryFrame: CGRect?
  let primaryItems: [ItemRect]
  let secondaryItems: [ItemRect]
  let primaryDividersX: [CGFloat]
  let secondaryDividersX: [CGFloat]

  static func compute(
    selection: CGRect,
    screenBounds: CGRect,
    state: ToolbarState,
    store: AnnotationStore
  ) -> ToolbarLayout {
    let subbarMode = state.subbarMode(store: store)

    // Primary bar: 6 tools (5 gaps) | 1 attr | undo/redo (1 gap) | cancel + confirm (1 gap)
    let primaryWidth: CGFloat =
      barPaddingX * 2
      + iconButtonSize * 11
      + itemGap * 7
      + dividerWidth * 3

    let secondaryWidth: CGFloat? = subbarMode.map { mode in
      switch mode {
      case .stroke:
        // 6 swatches | 3 widths
        let swatchSize: CGFloat = 24
        let widthBtnSize: CGFloat = 26
        return barPaddingX * 2
          + swatchSize * 6 + itemGap * 5
          + dividerWidth
          + widthBtnSize * 3 + itemGap * 2
      case .spotlight:
        // 3 dim pills | Clear
        let pillWidth: CGFloat = 44
        let clearWidth: CGFloat = 52
        return barPaddingX * 2
          + pillWidth * 3 + itemGap * 2
          + dividerWidth
          + clearWidth
      }
    }

    let placement = RegionGeometry.placeFloatingBars(
      selection: selection,
      screenBounds: screenBounds,
      primarySize: CGSize(width: primaryWidth, height: primaryHeight),
      secondarySize: secondaryWidth.map { CGSize(width: $0, height: subbarHeight) }
    )

    var primaryItems: [ItemRect] = []
    var primaryDividersX: [CGFloat] = []
    var x = placement.primary.minX + barPaddingX
    let y = placement.primary.minY + (primaryHeight - iconButtonSize) * 0.5

    func addPrimary(_ hit: ToolbarHit, width: CGFloat = iconButtonSize, gapAfter: Bool = true) {
      primaryItems.append(ItemRect(hit: hit, frame: CGRect(x: x, y: y, width: width, height: iconButtonSize)))
      x += width + (gapAfter ? itemGap : 0)
    }

    func addPrimaryDivider() {
      primaryDividersX.append(x + dividerWidth * 0.5)
      x += dividerWidth
    }

    for (index, tool) in AnnotationTool.drawableToolbarOrder.enumerated() {
      addPrimary(.tool(tool), gapAfter: index < AnnotationTool.drawableToolbarOrder.count - 1)
    }
    addPrimaryDivider()
    addPrimary(.attributeToggle, gapAfter: false)
    addPrimaryDivider()
    addPrimary(.undo)
    addPrimary(.redo, gapAfter: false)
    addPrimaryDivider()
    addPrimary(.cancel)
    addPrimary(.confirm, gapAfter: false)

    var secondaryItems: [ItemRect] = []
    var secondaryDividersX: [CGFloat] = []

    if let secondaryFrame = placement.secondary, let mode = subbarMode {
      var sx = secondaryFrame.minX + barPaddingX
      switch mode {
      case .stroke:
        let swatchSize: CGFloat = 24
        let swatchY = secondaryFrame.minY + (subbarHeight - swatchSize) * 0.5
        for (index, ink) in InkColor.allCases.enumerated() {
          secondaryItems.append(
            ItemRect(
              hit: .colorSwatch(ink),
              frame: CGRect(x: sx, y: swatchY, width: swatchSize, height: swatchSize)
            )
          )
          sx += swatchSize + (index < InkColor.allCases.count - 1 ? itemGap : 0)
        }
        secondaryDividersX.append(sx + dividerWidth * 0.5)
        sx += dividerWidth

        let widthBtnSize: CGFloat = 26
        let widthY = secondaryFrame.minY + (subbarHeight - widthBtnSize) * 0.5
        for (index, stroke) in AnnotationStrokeWidth.allCases.enumerated() {
          secondaryItems.append(
            ItemRect(
              hit: .strokeWidth(stroke),
              frame: CGRect(x: sx, y: widthY, width: widthBtnSize, height: widthBtnSize)
            )
          )
          sx += widthBtnSize + (index < AnnotationStrokeWidth.allCases.count - 1 ? itemGap : 0)
        }

      case .spotlight:
        let pillHeight: CGFloat = 24
        let pillWidth: CGFloat = 44
        let pillY = secondaryFrame.minY + (subbarHeight - pillHeight) * 0.5
        for (index, dim) in SpotlightDim.allCases.enumerated() {
          secondaryItems.append(
            ItemRect(
              hit: .spotlightDim(dim),
              frame: CGRect(x: sx, y: pillY, width: pillWidth, height: pillHeight)
            )
          )
          sx += pillWidth + (index < SpotlightDim.allCases.count - 1 ? itemGap : 0)
        }
        secondaryDividersX.append(sx + dividerWidth * 0.5)
        sx += dividerWidth

        secondaryItems.append(
          ItemRect(
            hit: .clearSpotlights,
            frame: CGRect(x: sx, y: pillY, width: 52, height: pillHeight)
          )
        )
      }
    }

    return ToolbarLayout(
      primaryFrame: placement.primary,
      secondaryFrame: placement.secondary,
      primaryItems: primaryItems,
      secondaryItems: secondaryItems,
      primaryDividersX: primaryDividersX,
      secondaryDividersX: secondaryDividersX
    )
  }

  func hitTest(_ point: CGPoint) -> ToolbarHit? {
    for item in primaryItems where item.frame.contains(point) {
      return item.hit
    }
    if primaryFrame.contains(point) {
      return .barBody
    }
    for item in secondaryItems where item.frame.contains(point) {
      return item.hit
    }
    if let secondaryFrame, secondaryFrame.contains(point) {
      return .barBody
    }
    return nil
  }

  func contains(_ point: CGPoint) -> Bool {
    primaryFrame.contains(point) || (secondaryFrame?.contains(point) ?? false)
  }
}

/// Renders the floating primary toolbar and secondary attribute bar directly with CoreGraphics.
enum ToolbarRenderer {
  static func draw(
    in ctx: CGContext,
    layout: ToolbarLayout,
    state: ToolbarState,
    store: AnnotationStore
  ) {
    drawBarShell(
      in: ctx,
      frame: layout.primaryFrame,
      fill: RegionTheme.barBackground,
      dividersX: layout.primaryDividersX
    )

    for item in layout.primaryItems {
      drawPrimaryItem(in: ctx, item: item, state: state, store: store)
    }

    if let secondaryFrame = layout.secondaryFrame {
      drawBarShell(
        in: ctx,
        frame: secondaryFrame,
        fill: RegionTheme.subbarBackground,
        dividersX: layout.secondaryDividersX
      )
      for item in layout.secondaryItems {
        drawSecondaryItem(in: ctx, item: item, state: state, store: store)
      }
    }
  }

  private static func drawBarShell(
    in ctx: CGContext,
    frame: CGRect,
    fill: CGColor,
    dividersX: [CGFloat]
  ) {
    ctx.saveGState()
    let path = CGPath(
      roundedRect: frame,
      cornerWidth: RegionTheme.barCornerRadius,
      cornerHeight: RegionTheme.barCornerRadius,
      transform: nil
    )
    // CGContext shadow offset is always in unflipped device coordinates (+y points up).
    ctx.setShadow(
      offset: CGSize(width: 0, height: -6),
      blur: 18,
      color: RegionTheme.rgba(0, 0, 0, alpha: 0.42)
    )
    ctx.addPath(path)
    ctx.setFillColor(fill)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    let borderPath = CGPath(
      roundedRect: frame.insetBy(dx: 0.5, dy: 0.5),
      cornerWidth: RegionTheme.barCornerRadius - 0.5,
      cornerHeight: RegionTheme.barCornerRadius - 0.5,
      transform: nil
    )
    ctx.addPath(borderPath)
    ctx.setStrokeColor(RegionTheme.borderDefault)
    ctx.setLineWidth(1)
    ctx.strokePath()

    ctx.setStrokeColor(RegionTheme.borderSubtle)
    ctx.setLineWidth(1)
    for dividerX in dividersX {
      let x = dividerX.rounded() + 0.5
      ctx.move(to: CGPoint(x: x, y: frame.minY + 8))
      ctx.addLine(to: CGPoint(x: x, y: frame.maxY - 8))
    }
    ctx.strokePath()
    ctx.restoreGState()
  }

  private static func drawPrimaryItem(
    in ctx: CGContext,
    item: ToolbarLayout.ItemRect,
    state: ToolbarState,
    store: AnnotationStore
  ) {
    let isHovered = state.hovered == item.hit
    let isPressed = state.pressed == item.hit

    switch item.hit {
    case .confirm:
      drawIconButtonBackground(in: ctx, rect: item.frame, active: false, hovered: isHovered || isPressed)
      let mark = isPressed
        ? RegionTheme.accentPress
        : (isHovered ? RegionTheme.accentHover : RegionTheme.accentBase)
      drawConfirmMark(in: ctx, rect: item.frame, color: mark)

    case .tool(let tool):
      let isActive = state.tool == tool
      drawIconButtonBackground(in: ctx, rect: item.frame, active: isActive, hovered: isHovered)
      let strokeColor = isActive ? RegionTheme.accentBase : RegionTheme.textPrimary
      drawToolIcon(in: ctx, tool: tool, rect: item.frame, color: strokeColor)

    case .attributeToggle:
      drawIconButtonBackground(in: ctx, rect: item.frame, active: state.subbarOpen, hovered: isHovered)
      if state.isSpotlightContext(store: store) {
        drawCenteredText(
          store.spotlightDim.label,
          in: item.frame,
          font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
          color: state.subbarOpen ? RegionTheme.accentBase : RegionTheme.textPrimary
        )
      } else {
        let dotSize: CGFloat = 12
        let dotRect = CGRect(
          x: item.frame.midX - dotSize * 0.5,
          y: item.frame.midY - dotSize * 0.5,
          width: dotSize,
          height: dotSize
        )
        ctx.saveGState()
        ctx.setFillColor(state.activeColor(store: store).cgColor)
        ctx.fillEllipse(in: dotRect)
        ctx.setStrokeColor(RegionTheme.textPrimary.copy(alpha: 0.6) ?? RegionTheme.textPrimary)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: dotRect)
        ctx.restoreGState()
      }

    case .undo:
      let enabled = store.canUndo
      drawIconButtonBackground(in: ctx, rect: item.frame, active: false, hovered: enabled && isHovered)
      drawUndoRedoIcon(
        in: ctx,
        rect: item.frame,
        isRedo: false,
        color: enabled ? RegionTheme.textPrimary : RegionTheme.textDisabled
      )

    case .redo:
      let enabled = store.canRedo
      drawIconButtonBackground(in: ctx, rect: item.frame, active: false, hovered: enabled && isHovered)
      drawUndoRedoIcon(
        in: ctx,
        rect: item.frame,
        isRedo: true,
        color: enabled ? RegionTheme.textPrimary : RegionTheme.textDisabled
      )

    case .cancel:
      drawIconButtonBackground(in: ctx, rect: item.frame, active: false, hovered: isHovered || isPressed)
      drawCancelIcon(
        in: ctx,
        rect: item.frame,
        color: (isHovered || isPressed) ? RegionTheme.textPrimary : RegionTheme.textSecondary
      )

    default:
      break
    }
  }

  private static func drawSecondaryItem(
    in ctx: CGContext,
    item: ToolbarLayout.ItemRect,
    state: ToolbarState,
    store: AnnotationStore
  ) {
    let isHovered = state.hovered == item.hit

    switch item.hit {
    case .colorSwatch(let ink):
      let isSelected = state.activeColor(store: store) == ink
      if isHovered && !isSelected {
        fillRoundedRect(in: ctx, rect: item.frame, radius: 12, color: RegionTheme.surfaceHover)
      }
      let dotSize: CGFloat = 14
      let dotRect = CGRect(
        x: item.frame.midX - dotSize * 0.5,
        y: item.frame.midY - dotSize * 0.5,
        width: dotSize,
        height: dotSize
      )
      ctx.saveGState()
      if isSelected {
        ctx.setStrokeColor(RegionTheme.textPrimary)
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: dotRect.insetBy(dx: -2.5, dy: -2.5))
      }
      ctx.setFillColor(ink.cgColor)
      ctx.fillEllipse(in: dotRect)
      if ink == .charcoal {
        ctx.setStrokeColor(RegionTheme.borderDefault)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: dotRect)
      }
      ctx.restoreGState()

    case .strokeWidth(let stroke):
      let isSelected = state.activeWidth(store: store) == stroke
      drawIconButtonBackground(in: ctx, rect: item.frame, active: isSelected, hovered: isHovered)
      let mark = isSelected ? RegionTheme.accentBase : RegionTheme.textPrimary
      if state.isTextContext(store: store) {
        drawTypeSizeMark(in: ctx, rect: item.frame, size: stroke, color: mark)
      } else {
        let d = stroke.indicatorDiameter
        let dotRect = CGRect(
          x: item.frame.midX - d * 0.5,
          y: item.frame.midY - d * 0.5,
          width: d,
          height: d
        )
        ctx.saveGState()
        ctx.setFillColor(mark)
        ctx.fillEllipse(in: dotRect)
        ctx.restoreGState()
      }

    case .spotlightDim(let dim):
      let isSelected = store.spotlightDim == dim
      drawIconButtonBackground(in: ctx, rect: item.frame, active: isSelected, hovered: isHovered)
      drawCenteredText(
        dim.label,
        in: item.frame,
        font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: isSelected ? .semibold : .medium),
        color: isSelected ? RegionTheme.accentBase : RegionTheme.textPrimary
      )

    case .clearSpotlights:
      let enabled = store.hasSpotlights
      drawIconButtonBackground(in: ctx, rect: item.frame, active: false, hovered: enabled && isHovered)
      drawCenteredText(
        "Clear",
        in: item.frame,
        font: NSFont.systemFont(ofSize: 11, weight: .medium),
        color: enabled ? RegionTheme.textSecondary : RegionTheme.textDisabled
      )

    default:
      break
    }
  }

  private static func drawIconButtonBackground(
    in ctx: CGContext,
    rect: CGRect,
    active: Bool,
    hovered: Bool
  ) {
    if active {
      fillRoundedRect(in: ctx, rect: rect, radius: RegionTheme.buttonCornerRadius, color: RegionTheme.accentTint)
      strokeRoundedRect(
        in: ctx,
        rect: rect.insetBy(dx: 0.5, dy: 0.5),
        radius: RegionTheme.buttonCornerRadius - 0.5,
        color: RegionTheme.accentBorder,
        lineWidth: 1
      )
    } else if hovered {
      fillRoundedRect(in: ctx, rect: rect, radius: RegionTheme.buttonCornerRadius, color: RegionTheme.surfaceHover)
    }
  }

  private static func fillRoundedRect(in ctx: CGContext, rect: CGRect, radius: CGFloat, color: CGColor) {
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.setFillColor(color)
    ctx.fillPath()
    ctx.restoreGState()
  }

  private static func strokeRoundedRect(
    in ctx: CGContext,
    rect: CGRect,
    radius: CGFloat,
    color: CGColor,
    lineWidth: CGFloat
  ) {
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.setStrokeColor(color)
    ctx.setLineWidth(lineWidth)
    ctx.strokePath()
    ctx.restoreGState()
  }

  // MARK: - Vector Icons

  private static func drawTypeSizeMark(
    in ctx: CGContext,
    rect: CGRect,
    size: AnnotationStrokeWidth,
    color: CGColor
  ) {
    let scale: CGFloat
    switch size {
    case .small: scale = 0.72
    case .medium: scale = 1
    case .large: scale = 1.28
    }
    let cx = rect.midX
    let cy = rect.midY
    ctx.saveGState()
    ctx.setStrokeColor(color)
    ctx.setLineWidth(1.4)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: cx - 3.2 * scale, y: cy + 4.0 * scale))
    ctx.addLine(to: CGPoint(x: cx, y: cy - 4.4 * scale))
    ctx.addLine(to: CGPoint(x: cx + 3.2 * scale, y: cy + 4.0 * scale))
    ctx.move(to: CGPoint(x: cx - 1.7 * scale, y: cy + 1.0 * scale))
    ctx.addLine(to: CGPoint(x: cx + 1.7 * scale, y: cy + 1.0 * scale))
    ctx.strokePath()
    ctx.restoreGState()
  }

  private static func drawToolIcon(
    in ctx: CGContext,
    tool: AnnotationTool,
    rect: CGRect,
    color: CGColor
  ) {
    ctx.saveGState()
    ctx.setStrokeColor(color)
    ctx.setFillColor(color)
    ctx.setLineWidth(1.5)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    let cx = rect.midX
    let cy = rect.midY

    switch tool {
    case .rect:
      let box = CGRect(x: cx - 6.5, y: cy - 5, width: 13, height: 10)
      ctx.addPath(CGPath(roundedRect: box, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
      ctx.strokePath()

    case .spotlight:
      // Outer dashed frame + lit center rectangle.
      let outer = CGRect(x: cx - 7, y: cy - 5.5, width: 14, height: 11)
      ctx.saveGState()
      ctx.setLineDash(phase: 0, lengths: [2.5, 2])
      ctx.stroke(outer)
      ctx.restoreGState()
      let inner = CGRect(x: cx - 3.5, y: cy - 2.5, width: 7, height: 5)
      ctx.fill(inner)

    case .line:
      ctx.move(to: CGPoint(x: cx - 6, y: cy + 5.5))
      ctx.addLine(to: CGPoint(x: cx + 6, y: cy - 5.5))
      ctx.strokePath()

    case .arrow:
      let start = CGPoint(x: cx - 6, y: cy + 5.5)
      let end = CGPoint(x: cx + 6, y: cy - 5.5)
      ctx.move(to: start)
      ctx.addLine(to: end)
      ctx.move(to: CGPoint(x: end.x - 5.5, y: end.y))
      ctx.addLine(to: end)
      ctx.addLine(to: CGPoint(x: end.x, y: end.y + 5.5))
      ctx.strokePath()

    case .freehand:
      ctx.move(to: CGPoint(x: cx - 6.5, y: cy + 4))
      ctx.addCurve(
        to: CGPoint(x: cx + 6.5, y: cy - 3.5),
        control1: CGPoint(x: cx - 2, y: cy - 6),
        control2: CGPoint(x: cx + 2, y: cy + 6)
      )
      ctx.strokePath()

    case .text:
      ctx.move(to: CGPoint(x: cx - 5, y: cy - 5))
      ctx.addLine(to: CGPoint(x: cx + 5, y: cy - 5))
      ctx.move(to: CGPoint(x: cx, y: cy - 5))
      ctx.addLine(to: CGPoint(x: cx, y: cy + 5.5))
      ctx.strokePath()

    case .select:
      break
    }

    ctx.restoreGState()
  }

  private static func drawUndoRedoIcon(
    in ctx: CGContext,
    rect: CGRect,
    isRedo: Bool,
    color: CGColor
  ) {
    ctx.saveGState()
    ctx.setStrokeColor(color)
    ctx.setLineWidth(1.5)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    let cx = rect.midX
    let cy = rect.midY
    let dir: CGFloat = isRedo ? 1 : -1

    ctx.move(to: CGPoint(x: cx + dir * 5.5, y: cy - 2))
    ctx.addLine(to: CGPoint(x: cx - dir * 1.5, y: cy - 2))
    ctx.addQuadCurve(
      to: CGPoint(x: cx - dir * 5.5, y: cy + 2.5),
      control: CGPoint(x: cx - dir * 5.5, y: cy - 2)
    )
    ctx.addLine(to: CGPoint(x: cx - dir * 5.5, y: cy + 4.5))
    ctx.strokePath()

    let tip = CGPoint(x: cx + dir * 6, y: cy - 2)
    ctx.move(to: CGPoint(x: tip.x - dir * 3.5, y: tip.y - 3))
    ctx.addLine(to: tip)
    ctx.addLine(to: CGPoint(x: tip.x - dir * 3.5, y: tip.y + 3))
    ctx.strokePath()

    ctx.restoreGState()
  }

  /// Check stamped into the confirm button. Same geometry and stroke weight as the
  /// Windows overlay icon, so the mark does not outgrow the cancel glyph beside it.
  private static func drawConfirmMark(in ctx: CGContext, rect: CGRect, color: CGColor) {
    ctx.saveGState()
    ctx.setStrokeColor(color)
    ctx.setLineWidth(1.5)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    let c = CGPoint(x: rect.midX, y: rect.midY)
    ctx.move(to: CGPoint(x: c.x - 4.5, y: c.y + 0.3))
    ctx.addLine(to: CGPoint(x: c.x - 1.3, y: c.y + 3.6))
    ctx.addLine(to: CGPoint(x: c.x + 4.8, y: c.y - 3.4))
    ctx.strokePath()
    ctx.restoreGState()
  }

  private static func drawCancelIcon(in ctx: CGContext, rect: CGRect, color: CGColor) {
    ctx.saveGState()
    ctx.setStrokeColor(color)
    ctx.setLineWidth(1.5)
    ctx.setLineCap(.round)
    let cx = rect.midX
    let cy = rect.midY
    let r: CGFloat = 4.5
    ctx.move(to: CGPoint(x: cx - r, y: cy - r))
    ctx.addLine(to: CGPoint(x: cx + r, y: cy + r))
    ctx.move(to: CGPoint(x: cx + r, y: cy - r))
    ctx.addLine(to: CGPoint(x: cx - r, y: cy + r))
    ctx.strokePath()
    ctx.restoreGState()
  }

  private static func drawCenteredText(
    _ text: String,
    in rect: CGRect,
    font: NSFont,
    color: CGColor
  ) {
    let attributes: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: RegionTheme.nsColor(color),
    ]
    let nsText = text as NSString
    let size = nsText.size(withAttributes: attributes)
    let origin = CGPoint(
      x: rect.midX - size.width * 0.5,
      y: rect.midY - size.height * 0.5
    )
    nsText.draw(at: origin, withAttributes: attributes)
  }
}
