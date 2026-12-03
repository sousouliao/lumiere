import AppKit
import CoreGraphics

/// Eight-way resize handles around the active selection rectangle.
enum SelectionHandle: CaseIterable, Equatable, Sendable {
  case topLeft
  case top
  case topRight
  case right
  case bottomRight
  case bottom
  case bottomLeft
  case left

  func center(in rect: CGRect) -> CGPoint {
    switch self {
    case .topLeft: return CGPoint(x: rect.minX, y: rect.minY)
    case .top: return CGPoint(x: rect.midX, y: rect.minY)
    case .topRight: return CGPoint(x: rect.maxX, y: rect.minY)
    case .right: return CGPoint(x: rect.maxX, y: rect.midY)
    case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
    case .bottom: return CGPoint(x: rect.midX, y: rect.maxY)
    case .bottomLeft: return CGPoint(x: rect.minX, y: rect.maxY)
    case .left: return CGPoint(x: rect.minX, y: rect.midY)
    }
  }
}

/// Computed placement for the floating primary toolbar and optional secondary attribute bar.
struct FloatingBarPlacement: Equatable, Sendable {
  let primary: CGRect
  let secondary: CGRect?
}

/// Pure, AppKit-independent geometry helpers for Region selection, resizing, translation,
/// and floating toolbar placement. All coordinates use flipped screen-local logical points
/// (origin at top-left of the active display).
enum RegionGeometry {
  static func normalizedRect(from start: CGPoint, to end: CGPoint, clampedTo bounds: CGRect) -> CGRect {
    let clampedStart = clampPoint(start, to: bounds)
    let clampedEnd = clampPoint(end, to: bounds)
    return CGRect(
      x: min(clampedStart.x, clampedEnd.x),
      y: min(clampedStart.y, clampedEnd.y),
      width: abs(clampedEnd.x - clampedStart.x),
      height: abs(clampedEnd.y - clampedStart.y)
    )
  }

  static func clampPoint(_ point: CGPoint, to bounds: CGRect) -> CGPoint {
    CGPoint(
      x: min(max(point.x, bounds.minX), bounds.maxX),
      y: min(max(point.y, bounds.minY), bounds.maxY)
    )
  }

  static func isValidSelection(_ rect: CGRect, within bounds: CGRect) -> Bool {
    rect.width >= RegionTheme.minimumSelectionWidth
      && rect.height >= RegionTheme.minimumSelectionHeight
      && rect.minX >= bounds.minX - 0.5
      && rect.minY >= bounds.minY - 0.5
      && rect.maxX <= bounds.maxX + 0.5
      && rect.maxY <= bounds.maxY + 0.5
  }

  static func hitTestHandle(
    at point: CGPoint,
    in rect: CGRect,
    hitRadius: CGFloat = RegionTheme.handleHitRadius
  ) -> SelectionHandle? {
    // Check corners before edges so corner grabs win on small selections.
    let ordered: [SelectionHandle] = [
      .topLeft, .topRight, .bottomRight, .bottomLeft,
      .top, .right, .bottom, .left,
    ]
    for handle in ordered {
      let center = handle.center(in: rect)
      if abs(point.x - center.x) <= hitRadius && abs(point.y - center.y) <= hitRadius {
        return handle
      }
    }
    return nil
  }

  static func resize(
    rect: CGRect,
    handle: SelectionHandle,
    to rawPoint: CGPoint,
    within bounds: CGRect,
    minWidth: CGFloat = RegionTheme.minimumSelectionWidth,
    minHeight: CGFloat = RegionTheme.minimumSelectionHeight
  ) -> CGRect {
    let point = clampPoint(rawPoint, to: bounds)
    var minX = rect.minX
    var maxX = rect.maxX
    var minY = rect.minY
    var maxY = rect.maxY

    switch handle {
    case .topLeft:
      minX = min(point.x, maxX - minWidth)
      minY = min(point.y, maxY - minHeight)
    case .top:
      minY = min(point.y, maxY - minHeight)
    case .topRight:
      maxX = max(point.x, minX + minWidth)
      minY = min(point.y, maxY - minHeight)
    case .right:
      maxX = max(point.x, minX + minWidth)
    case .bottomRight:
      maxX = max(point.x, minX + minWidth)
      maxY = max(point.y, minY + minHeight)
    case .bottom:
      maxY = max(point.y, minY + minHeight)
    case .bottomLeft:
      minX = min(point.x, maxX - minWidth)
      maxY = max(point.y, minY + minHeight)
    case .left:
      minX = min(point.x, maxX - minWidth)
    }

    minX = max(minX, bounds.minX)
    minY = max(minY, bounds.minY)
    maxX = min(maxX, bounds.maxX)
    maxY = min(maxY, bounds.maxY)

    return CGRect(
      x: minX,
      y: minY,
      width: max(minWidth, maxX - minX),
      height: max(minHeight, maxY - minY)
    )
  }

  static func translate(
    rect: CGRect,
    by delta: CGPoint,
    within bounds: CGRect
  ) -> CGRect {
    let width = min(rect.width, bounds.width)
    let height = min(rect.height, bounds.height)
    let x = min(max(rect.minX + delta.x, bounds.minX), bounds.maxX - width)
    let y = min(max(rect.minY + delta.y, bounds.minY), bounds.maxY - height)
    return CGRect(x: x, y: y, width: width, height: height)
  }

  static func placeFloatingBars(
    selection: CGRect,
    screenBounds: CGRect,
    primarySize: CGSize,
    secondarySize: CGSize?
  ) -> FloatingBarPlacement {
    let margin = RegionTheme.barEdgeMargin
    let gap = RegionTheme.barGap
    let subGap = RegionTheme.subbarGap

    let totalStackHeight = primarySize.height + (secondarySize.map { $0.height + subGap } ?? 0)

    let primaryX = clampX(
      selection.maxX - primarySize.width,
      width: primarySize.width,
      within: screenBounds,
      margin: margin
    )

    let primaryY: CGFloat
    let placeSecondaryBelow: Bool

    let belowPrimaryY = selection.maxY + gap
    let abovePrimaryY = selection.minY - gap - primarySize.height

    if belowPrimaryY + totalStackHeight <= screenBounds.maxY - margin {
      // Room below selection for both primary and secondary bars.
      primaryY = belowPrimaryY
      placeSecondaryBelow = true
    } else if selection.minY - gap - totalStackHeight >= screenBounds.minY + margin {
      // Room above selection for both bars.
      primaryY = abovePrimaryY
      placeSecondaryBelow = false
    } else if belowPrimaryY + primarySize.height <= screenBounds.maxY - margin {
      // Room below for primary only; secondary opens above primary if needed.
      primaryY = belowPrimaryY
      placeSecondaryBelow = false
    } else if abovePrimaryY >= screenBounds.minY + margin {
      primaryY = abovePrimaryY
      placeSecondaryBelow = true
    } else {
      // Full-screen or near-full-screen selection: inset cleanly near the bottom-right.
      primaryY = min(
        max(selection.maxY - margin - primarySize.height, screenBounds.minY + margin),
        screenBounds.maxY - margin - primarySize.height
      )
      placeSecondaryBelow = false
    }

    let primaryRect = CGRect(origin: CGPoint(x: primaryX, y: primaryY), size: primarySize)

    guard let secondarySize else {
      return FloatingBarPlacement(primary: primaryRect, secondary: nil)
    }

    let secondaryX = clampX(
      primaryRect.minX,
      width: secondarySize.width,
      within: screenBounds,
      margin: margin
    )

    let preferredSecondaryY = placeSecondaryBelow
      ? primaryRect.maxY + subGap
      : primaryRect.minY - subGap - secondarySize.height

    let secondaryY: CGFloat
    if preferredSecondaryY >= screenBounds.minY + margin
      && preferredSecondaryY + secondarySize.height <= screenBounds.maxY - margin
    {
      secondaryY = preferredSecondaryY
    } else {
      let alternateY = placeSecondaryBelow
        ? primaryRect.minY - subGap - secondarySize.height
        : primaryRect.maxY + subGap
      secondaryY = min(
        max(alternateY, screenBounds.minY + margin),
        screenBounds.maxY - margin - secondarySize.height
      )
    }

    return FloatingBarPlacement(
      primary: primaryRect,
      secondary: CGRect(origin: CGPoint(x: secondaryX, y: secondaryY), size: secondarySize)
    )
  }

  private static func clampX(
    _ preferredMinX: CGFloat,
    width: CGFloat,
    within bounds: CGRect,
    margin: CGFloat
  ) -> CGFloat {
    let minX = bounds.minX + margin
    let maxX = max(minX, bounds.maxX - margin - width)
    return min(max(preferredMinX, minX), maxX)
  }
}

/// Preserves the public projection API verified by `NativeRegionSelectionGeometryTests`.
enum NativeRegionSelectionGeometry {
  static func project(
    rect: NSRect,
    viewSize: NSSize,
    logicalSize: LogicalSize
  ) -> CaptureGeometry? {
    guard viewSize.width > 0, viewSize.height > 0,
      logicalSize.width > 0, logicalSize.height > 0,
      rect.minX >= -0.5, rect.minY >= -0.5,
      rect.maxX <= viewSize.width + 0.5, rect.maxY <= viewSize.height + 0.5
    else { return nil }

    let clampedMinX = max(0, rect.minX)
    let clampedMinY = max(0, rect.minY)
    let clampedMaxX = min(viewSize.width, rect.maxX)
    let clampedMaxY = min(viewSize.height, rect.maxY)
    let width = Double((clampedMaxX - clampedMinX) / viewSize.width) * logicalSize.width
    let height = Double((clampedMaxY - clampedMinY) / viewSize.height) * logicalSize.height
    guard width >= Double(RegionTheme.minimumSelectionWidth),
      height >= Double(RegionTheme.minimumSelectionHeight)
    else { return nil }

    return CaptureGeometry(
      coordinateSpace: "target-logical",
      x: Double(clampedMinX / viewSize.width) * logicalSize.width,
      y: Double(clampedMinY / viewSize.height) * logicalSize.height,
      width: width,
      height: height
    )
  }
}
