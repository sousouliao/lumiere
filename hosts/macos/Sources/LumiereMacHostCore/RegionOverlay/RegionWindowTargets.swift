import CoreGraphics
import Foundation

/// Per-frozen-frame top-level window bounds in flipped display-local logical points,
/// ordered front-to-back so hover hit-testing resolves the topmost visible window.
enum RegionWindowTargets {
  struct Entry: Equatable, Sendable {
    let ownerPID: pid_t
    let layer: Int
    let alpha: Double
    let bounds: CGRect
  }

  /// Captures a synchronous front-to-back snapshot of visible normal-layer windows
  /// intersecting `displayID` at the exact moment a frozen frame is acquired.
  static func snapshot(
    for displayID: CGDirectDisplayID,
    excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier
  ) -> [CGRect] {
    let displayBounds = CGDisplayBounds(displayID)
    guard displayBounds.width > 0, displayBounds.height > 0 else { return [] }

    let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
    guard let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
    else {
      return []
    }

    let entries: [Entry] = rawList.compactMap { info in
      guard
        let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
        let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue,
        let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
        let bounds = CGRect(dictionaryRepresentation: boundsDict)
      else {
        return nil
      }
      let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
      return Entry(ownerPID: ownerPID, layer: layer, alpha: alpha, bounds: bounds)
    }

    return resolve(entries: entries, displayBounds: displayBounds, excludingPID: excludingPID)
  }

  /// Pure filtering and coordinate projection for unit testing.
  static func resolve(
    entries: [Entry],
    displayBounds: CGRect,
    excludingPID: pid_t
  ) -> [CGRect] {
    guard displayBounds.width > 0, displayBounds.height > 0 else { return [] }

    var results: [CGRect] = []
    results.reserveCapacity(entries.count)

    for entry in entries {
      // Keep only standard application windows from other processes.
      guard entry.ownerPID != excludingPID,
        entry.layer == 0,
        entry.alpha > 0.01
      else {
        continue
      }

      guard let localRect = clipWindowRect(entry.bounds, to: displayBounds) else {
        continue
      }

      // Skip degenerate slivers that cannot form a valid Region selection.
      guard localRect.width >= RegionTheme.minimumSelectionWidth,
        localRect.height >= RegionTheme.minimumSelectionHeight
      else {
        continue
      }

      // Deduplicate identical stacked frames (e.g. auxiliary shadow/backing windows).
      if !results.contains(where: { approxEqual($0, localRect) }) {
        results.append(localRect)
      }
    }

    return results
  }

  /// Clips a CG global-space window rectangle against `displayBounds` and projects it
  /// into display-local flipped logical coordinates (`origin = (0, 0)` at display top-left).
  static func clipWindowRect(_ windowBounds: CGRect, to displayBounds: CGRect) -> CGRect? {
    let intersection = windowBounds.intersection(displayBounds)
    guard !intersection.isNull, !intersection.isEmpty,
      intersection.width > 0, intersection.height > 0
    else {
      return nil
    }
    return CGRect(
      x: intersection.minX - displayBounds.minX,
      y: intersection.minY - displayBounds.minY,
      width: intersection.width,
      height: intersection.height
    )
  }

  /// Returns the frontmost snapped window containing `point`, if any.
  static func hitTest(at point: CGPoint, in windows: [CGRect]) -> CGRect? {
    windows.first(where: { $0.contains(point) })
  }

  private static func approxEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 0.5) -> Bool {
    abs(a.minX - b.minX) <= tolerance
      && abs(a.minY - b.minY) <= tolerance
      && abs(a.width - b.width) <= tolerance
      && abs(a.height - b.height) <= tolerance
  }
}
