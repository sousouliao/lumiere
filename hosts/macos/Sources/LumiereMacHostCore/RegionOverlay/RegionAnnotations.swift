import CoreGraphics
import Foundation

/// Active Region overlay interaction tool.
/// Toolbar order follows ADR 0023 and ADR 0025: Rect, Spotlight, Line, Arrow, Freehand, Text.
enum AnnotationTool: Equatable, Sendable {
  case select
  case rect
  case spotlight
  case line
  case arrow
  case freehand
  case text

  static let drawableToolbarOrder: [AnnotationTool] = [
    .rect, .spotlight, .line, .arrow, .freehand, .text,
  ]
}

/// Six curated sRGB ink colors shared with the Windows native overlay.
enum InkColor: CaseIterable, Equatable, Sendable {
  case coral
  case amber
  case mint
  case cerulean
  case chalk
  case charcoal

  var srgbComponents: (r: CGFloat, g: CGFloat, b: CGFloat) {
    switch self {
    case .coral: return (232.0 / 255.0, 102.0 / 255.0, 90.0 / 255.0)
    case .amber: return (240.0 / 255.0, 180.0 / 255.0, 76.0 / 255.0)
    case .mint: return (107.0 / 255.0, 196.0 / 255.0, 132.0 / 255.0)
    case .cerulean: return (78.0 / 255.0, 161.0 / 255.0, 243.0 / 255.0)
    case .chalk: return (247.0 / 255.0, 245.0 / 255.0, 240.0 / 255.0)
    case .charcoal: return (24.0 / 255.0, 22.0 / 255.0, 21.0 / 255.0)
    }
  }

  var cgColor: CGColor {
    let c = srgbComponents
    return RegionTheme.rgba(c.r, c.g, c.b, alpha: 1.0)
  }
}

/// Three stroke weights in logical points.
enum AnnotationStrokeWidth: CaseIterable, Equatable, Sendable {
  case small
  case medium
  case large

  var points: CGFloat {
    switch self {
    case .small: return 2.0
    case .medium: return 3.5
    case .large: return 6.0
    }
  }

  var indicatorDiameter: CGFloat {
    switch self {
    case .small: return 4.5
    case .medium: return 7.0
    case .large: return 10.0
    }
  }
}

/// Three Spotlight dimming levels matching ADR 0023 (`40%`, `55%`, `72%`).
enum SpotlightDim: CaseIterable, Equatable, Sendable {
  case soft
  case standard
  case deep

  var alpha: CGFloat {
    switch self {
    case .soft: return 0.40
    case .standard: return 0.55
    case .deep: return 0.72
    }
  }

  var label: String {
    switch self {
    case .soft: return "40%"
    case .standard: return "55%"
    case .deep: return "72%"
    }
  }
}

/// Concrete geometric payload for a single annotation in display-local logical coordinates.
enum AnnotationKind: Equatable, Sendable {
  case rect(rect: CGRect, color: InkColor, width: AnnotationStrokeWidth)
  case spotlight(rect: CGRect)
  case line(start: CGPoint, end: CGPoint, color: InkColor, width: AnnotationStrokeWidth)
  case arrow(start: CGPoint, end: CGPoint, color: InkColor, width: AnnotationStrokeWidth)
  case freehand(points: [CGPoint], color: InkColor, width: AnnotationStrokeWidth)
  case text(
    origin: CGPoint,
    wrapWidth: CGFloat,
    string: String,
    color: InkColor,
    width: AnnotationStrokeWidth
  )

  var isSpotlight: Bool {
    if case .spotlight = self { return true }
    return false
  }

  var isText: Bool {
    if case .text = self { return true }
    return false
  }

  var color: InkColor? {
    switch self {
    case .rect(_, let color, _), .line(_, _, let color, _), .arrow(_, _, let color, _),
      .freehand(_, let color, _), .text(_, _, _, let color, _):
      return color
    case .spotlight:
      return nil
    }
  }

  var strokeWidth: AnnotationStrokeWidth? {
    switch self {
    case .rect(_, _, let width), .line(_, _, _, let width), .arrow(_, _, _, let width),
      .freehand(_, _, let width), .text(_, _, _, _, let width):
      return width
    case .spotlight:
      return nil
    }
  }

  func boundingBox() -> CGRect {
    switch self {
    case .rect(let rect, _, _), .spotlight(let rect):
      return rect
    case .line(let start, let end, _, _), .arrow(let start, let end, _, _):
      return CGRect(
        x: min(start.x, end.x),
        y: min(start.y, end.y),
        width: abs(end.x - start.x),
        height: abs(end.y - start.y)
      )
    case .freehand(let points, _, _):
      guard let first = points.first else { return .zero }
      var minX = first.x
      var maxX = first.x
      var minY = first.y
      var maxY = first.y
      for pt in points.dropFirst() {
        minX = min(minX, pt.x)
        maxX = max(maxX, pt.x)
        minY = min(minY, pt.y)
        maxY = max(maxY, pt.y)
      }
      return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    case .text(let origin, let wrapWidth, let string, _, let width):
      return RegionTextLayout.bounds(origin: origin, wrapWidth: wrapWidth, text: string, size: width)
    }
  }
}

struct AnnotationItem: Equatable, Sendable {
  let id: UInt64
  var kind: AnnotationKind
}

enum AnnotationHandle: Equatable, Sendable {
  case rectHandle(SelectionHandle)
  case arrowStart
  case arrowEnd
}

/// Immutable snapshot handed off from the overlay to the export pipeline.
struct RegionAnnotationSnapshot: Equatable, Sendable {
  let items: [AnnotationItem]
  let spotlightDim: SpotlightDim

  static let empty = RegionAnnotationSnapshot(items: [], spotlightDim: .standard)

  var isEmpty: Bool { items.isEmpty }
  var hasSpotlights: Bool { items.contains { $0.kind.isSpotlight } }
}

/// Self-contained annotation model with undo/redo history, selection, hit-testing,
/// translation, and handle-based resizing.
struct AnnotationStore: Equatable, Sendable {
  private struct HistoryEntry: Equatable, Sendable {
    let items: [AnnotationItem]
    let spotlightDim: SpotlightDim
  }

  private static let maxHistoryDepth = 100
  private static let minRectSide: CGFloat = 8
  private static let minArrowLength: CGFloat = 6

  private(set) var items: [AnnotationItem] = []
  private(set) var selectedID: UInt64?
  private(set) var spotlightDim: SpotlightDim = .standard

  private var nextID: UInt64 = 1
  private var undoStack: [HistoryEntry] = []
  private var redoStack: [HistoryEntry] = []

  var canUndo: Bool { !undoStack.isEmpty }
  var canRedo: Bool { !redoStack.isEmpty }
  var hasAnnotations: Bool { !items.isEmpty }
  var hasSpotlights: Bool { items.contains { $0.kind.isSpotlight } }

  var selectedItem: AnnotationItem? {
    guard let selectedID else { return nil }
    return items.first { $0.id == selectedID }
  }

  var snapshot: RegionAnnotationSnapshot {
    RegionAnnotationSnapshot(items: items, spotlightDim: spotlightDim)
  }

  mutating func reset() {
    items.removeAll()
    selectedID = nil
    spotlightDim = .standard
    undoStack.removeAll()
    redoStack.removeAll()
  }

  mutating func select(_ id: UInt64?) {
    if let id, items.contains(where: { $0.id == id }) {
      selectedID = id
    } else {
      selectedID = nil
    }
  }

  mutating func pushUndoCheckpoint() {
    let entry = HistoryEntry(items: items, spotlightDim: spotlightDim)
    if undoStack.last == entry { return }
    undoStack.append(entry)
    if undoStack.count > Self.maxHistoryDepth {
      undoStack.removeFirst(undoStack.count - Self.maxHistoryDepth)
    }
    redoStack.removeAll()
  }

  @discardableResult
  mutating func add(_ kind: AnnotationKind, selectNewItem: Bool = false) -> UInt64 {
    pushUndoCheckpoint()
    let id = nextID
    nextID += 1
    items.append(AnnotationItem(id: id, kind: kind))
    selectedID = selectNewItem ? id : nil
    return id
  }

  mutating func updateItem(id: UInt64, kind: AnnotationKind) {
    guard let index = items.firstIndex(where: { $0.id == id }) else { return }
    items[index].kind = kind
  }

  @discardableResult
  mutating func deleteSelected() -> Bool {
    guard let selectedID,
      let index = items.firstIndex(where: { $0.id == selectedID })
    else { return false }
    pushUndoCheckpoint()
    items.remove(at: index)
    self.selectedID = nil
    return true
  }

  @discardableResult
  mutating func clearSpotlights() -> Bool {
    guard hasSpotlights else { return false }
    pushUndoCheckpoint()
    items.removeAll { $0.kind.isSpotlight }
    if let selectedID, !items.contains(where: { $0.id == selectedID }) {
      self.selectedID = nil
    }
    return true
  }

  mutating func setSpotlightDim(_ dim: SpotlightDim) {
    guard spotlightDim != dim else { return }
    if hasSpotlights {
      pushUndoCheckpoint()
    }
    spotlightDim = dim
  }

  mutating func applyColorToSelected(_ color: InkColor) {
    mutateSelectedVector { kind in
      switch kind {
      case .rect(let rect, let existing, let width) where existing != color:
        return .rect(rect: rect, color: color, width: width)
      case .line(let start, let end, let existing, let width) where existing != color:
        return .line(start: start, end: end, color: color, width: width)
      case .arrow(let start, let end, let existing, let width) where existing != color:
        return .arrow(start: start, end: end, color: color, width: width)
      case .freehand(let points, let existing, let width) where existing != color:
        return .freehand(points: points, color: color, width: width)
      case .text(let origin, let wrapWidth, let string, let existing, let width) where existing != color:
        return .text(origin: origin, wrapWidth: wrapWidth, string: string, color: color, width: width)
      default:
        return nil
      }
    }
  }

  mutating func applyWidthToSelected(_ width: AnnotationStrokeWidth) {
    mutateSelectedVector { kind in
      switch kind {
      case .rect(let rect, let color, let existing) where existing != width:
        return .rect(rect: rect, color: color, width: width)
      case .line(let start, let end, let color, let existing) where existing != width:
        return .line(start: start, end: end, color: color, width: width)
      case .arrow(let start, let end, let color, let existing) where existing != width:
        return .arrow(start: start, end: end, color: color, width: width)
      case .freehand(let points, let color, let existing) where existing != width:
        return .freehand(points: points, color: color, width: width)
      case .text(let origin, let wrapWidth, let string, let color, let existing) where existing != width:
        return .text(origin: origin, wrapWidth: wrapWidth, string: string, color: color, width: width)
      default:
        return nil
      }
    }
  }

  /// Writes one text annotation. Blank text discards a new item and deletes an
  /// existing one. A real change is a single undo checkpoint.
  @discardableResult
  mutating func commitText(
    replacingID: UInt64?,
    origin: CGPoint,
    wrapWidth: CGFloat,
    string: String,
    color: InkColor,
    width: AnnotationStrokeWidth
  ) -> UInt64? {
    if TextSession.isBlank(string) {
      if let replacingID {
        select(replacingID)
        _ = deleteSelected()
      }
      return nil
    }
    let kind = AnnotationKind.text(
      origin: origin,
      wrapWidth: wrapWidth,
      string: string,
      color: color,
      width: width
    )
    if let replacingID {
      guard let index = items.firstIndex(where: { $0.id == replacingID }) else {
        return add(kind, selectNewItem: true)
      }
      if items[index].kind == kind {
        selectedID = replacingID
        return replacingID
      }
      pushUndoCheckpoint()
      items[index].kind = kind
      selectedID = replacingID
      return replacingID
    }
    return add(kind, selectNewItem: true)
  }

  @discardableResult
  mutating func undo() -> Bool {
    applyHistoryTransition(poppingFrom: \.undoStack, pushingTo: \.redoStack)
  }

  @discardableResult
  mutating func redo() -> Bool {
    applyHistoryTransition(poppingFrom: \.redoStack, pushingTo: \.undoStack)
  }

  private mutating func mutateSelectedVector(_ transform: (AnnotationKind) -> AnnotationKind?) {
    guard let selectedID,
      let index = items.firstIndex(where: { $0.id == selectedID }),
      let updated = transform(items[index].kind)
    else { return }
    pushUndoCheckpoint()
    items[index].kind = updated
  }

  private mutating func applyHistoryTransition(
    poppingFrom source: WritableKeyPath<Self, [HistoryEntry]>,
    pushingTo destination: WritableKeyPath<Self, [HistoryEntry]>
  ) -> Bool {
    guard let target = self[keyPath: source].popLast() else { return false }
    self[keyPath: destination].append(HistoryEntry(items: items, spotlightDim: spotlightDim))
    items = target.items
    spotlightDim = target.spotlightDim
    if let selectedID, !items.contains(where: { $0.id == selectedID }) {
      self.selectedID = nil
    }
    return true
  }

  // MARK: - Hit Testing

  func hitTestSelectedHandle(
    at point: CGPoint,
    hitRadius: CGFloat = RegionTheme.handleHitRadius
  ) -> AnnotationHandle? {
    guard let item = selectedItem else { return nil }
    switch item.kind {
    case .rect(let rect, _, _), .spotlight(let rect):
      guard let handle = RegionGeometry.hitTestHandle(at: point, in: rect, hitRadius: hitRadius)
      else { return nil }
      return .rectHandle(handle)
    case .line(let start, let end, _, _), .arrow(let start, let end, _, _):
      if hypot(point.x - end.x, point.y - end.y) <= hitRadius { return .arrowEnd }
      if hypot(point.x - start.x, point.y - start.y) <= hitRadius { return .arrowStart }
      return nil
    case .freehand, .text:
      return nil
    }
  }

  /// Resolves the topmost annotation under `point`. Vector annotations render above
  /// Spotlights, so they take hit-test precedence before falling back to Spotlights.
  func hitTextItem(at point: CGPoint) -> AnnotationItem? {
    guard let id = hitTestItem(at: point) else { return nil }
    return items.first { $0.id == id && $0.kind.isText }
  }

  func hitTestItem(at point: CGPoint, tolerance: CGFloat = 8) -> UInt64? {
    for item in items.reversed() where !item.kind.isSpotlight {
      if matches(item.kind, point: point, tolerance: tolerance) {
        return item.id
      }
    }
    for item in items.reversed() where item.kind.isSpotlight {
      if matches(item.kind, point: point, tolerance: tolerance) {
        return item.id
      }
    }
    return nil
  }

  // MARK: - Manipulation

  static func translated(
    _ kind: AnnotationKind,
    by delta: CGPoint,
    within selection: CGRect
  ) -> AnnotationKind {
    switch kind {
    case .rect(let rect, let color, let width):
      return .rect(
        rect: RegionGeometry.translate(rect: rect, by: delta, within: selection),
        color: color,
        width: width
      )
    case .spotlight(let rect):
      return .spotlight(rect: RegionGeometry.translate(rect: rect, by: delta, within: selection))
    case .line(let start, let end, let color, let width),
      .arrow(let start, let end, let color, let width):
      let box = CGRect(
        x: min(start.x, end.x),
        y: min(start.y, end.y),
        width: abs(end.x - start.x),
        height: abs(end.y - start.y)
      )
      let moved = RegionGeometry.translate(rect: box, by: delta, within: selection)
      let dx = moved.minX - box.minX
      let dy = moved.minY - box.minY
      let movedStart = CGPoint(x: start.x + dx, y: start.y + dy)
      let movedEnd = CGPoint(x: end.x + dx, y: end.y + dy)
      if case .line = kind {
        return .line(start: movedStart, end: movedEnd, color: color, width: width)
      }
      return .arrow(start: movedStart, end: movedEnd, color: color, width: width)
    case .freehand(let points, let color, let width):
      let box = kind.boundingBox()
      let moved = RegionGeometry.translate(rect: box, by: delta, within: selection)
      let dx = moved.minX - box.minX
      let dy = moved.minY - box.minY
      return .freehand(
        points: points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) },
        color: color,
        width: width
      )
    case .text(let origin, let wrapWidth, let string, let color, let width):
      let box = kind.boundingBox()
      let moved = RegionGeometry.translate(rect: box, by: delta, within: selection)
      return .text(
        origin: CGPoint(x: origin.x + moved.minX - box.minX, y: origin.y + moved.minY - box.minY),
        wrapWidth: wrapWidth,
        string: string,
        color: color,
        width: width
      )
    }
  }

  static func resized(
    _ kind: AnnotationKind,
    handle: AnnotationHandle,
    to rawPoint: CGPoint,
    within selection: CGRect
  ) -> AnnotationKind {
    let point = RegionGeometry.clampPoint(rawPoint, to: selection)
    switch (kind, handle) {
    case (.rect(let rect, let color, let width), .rectHandle(let rectHandle)):
      let resized = RegionGeometry.resize(
        rect: rect,
        handle: rectHandle,
        to: point,
        within: selection,
        minWidth: minRectSide,
        minHeight: minRectSide
      )
      return .rect(rect: resized, color: color, width: width)
    case (.spotlight(let rect), .rectHandle(let rectHandle)):
      let resized = RegionGeometry.resize(
        rect: rect,
        handle: rectHandle,
        to: point,
        within: selection,
        minWidth: minRectSide,
        minHeight: minRectSide
      )
      return .spotlight(rect: resized)
    case (.line(_, let end, let color, let width), .arrowStart):
      guard hypot(end.x - point.x, end.y - point.y) >= minArrowLength else { return kind }
      return .line(start: point, end: end, color: color, width: width)
    case (.line(let start, _, let color, let width), .arrowEnd):
      guard hypot(point.x - start.x, point.y - start.y) >= minArrowLength else { return kind }
      return .line(start: start, end: point, color: color, width: width)
    case (.arrow(_, let end, let color, let width), .arrowStart):
      guard hypot(end.x - point.x, end.y - point.y) >= minArrowLength else { return kind }
      return .arrow(start: point, end: end, color: color, width: width)
    case (.arrow(let start, _, let color, let width), .arrowEnd):
      guard hypot(point.x - start.x, point.y - start.y) >= minArrowLength else { return kind }
      return .arrow(start: start, end: point, color: color, width: width)
    default:
      return kind
    }
  }

  static func isValidDraft(_ kind: AnnotationKind) -> Bool {
    switch kind {
    case .rect(let rect, _, _), .spotlight(let rect):
      return rect.width >= minRectSide && rect.height >= minRectSide
    case .line(let start, let end, _, _), .arrow(let start, let end, _, _):
      return hypot(end.x - start.x, end.y - start.y) >= minArrowLength
    case .freehand(let points, _, _):
      return points.count >= 2
    case .text:
      return false
    }
  }

  // MARK: - Private Geometry Helpers

  private func matches(_ kind: AnnotationKind, point: CGPoint, tolerance: CGFloat) -> Bool {
    switch kind {
    case .rect(let rect, _, let width):
      let band = max(tolerance, width.points * 0.5 + 4)
      let outer = rect.insetBy(dx: -band, dy: -band)
      guard outer.contains(point) else { return false }
      let inner = rect.insetBy(dx: band, dy: band)
      return inner.isNull || inner.isEmpty || !inner.contains(point)
    case .spotlight(let rect):
      return rect.contains(point)
    case .line(let start, let end, _, let width), .arrow(let start, let end, _, let width):
      return Self.distanceToSegment(point, start, end) <= max(tolerance, width.points + 4)
    case .freehand(let points, _, let width):
      let threshold = max(tolerance, width.points + 4)
      guard points.count >= 2 else { return false }
      for i in 0..<(points.count - 1) {
        if Self.distanceToSegment(point, points[i], points[i + 1]) <= threshold {
          return true
        }
      }
      return false
    case .text:
      return kind.boundingBox().insetBy(dx: -tolerance, dy: -tolerance).contains(point)
    }
  }

  private static func distanceToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = b.x - a.x
    let dy = b.y - a.y
    let lenSq = dx * dx + dy * dy
    if lenSq <= 0.0001 {
      return hypot(p.x - a.x, p.y - a.y)
    }
    let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
    let projX = a.x + t * dx
    let projY = a.y + t * dy
    return hypot(p.x - projX, p.y - projY)
  }
}
