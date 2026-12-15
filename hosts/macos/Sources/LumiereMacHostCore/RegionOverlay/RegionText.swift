import AppKit
import CoreText
import Foundation

/// One open text-editing session. The string includes IME marked text while
/// composition is active. Nothing here is written to `AnnotationStore` until
/// the session ends.
struct TextSession: Equatable {
  static let notFound = NSRange(location: NSNotFound, length: 0)

  var replacingID: UInt64?
  var origin: CGPoint
  var wrapWidth: CGFloat
  var text: String
  var markedRange: NSRange
  var selectedRange: NSRange
  var color: InkColor
  var size: AnnotationStrokeWidth
  var baseline: String

  var hasMarkedText: Bool {
    markedRange.location != NSNotFound && markedRange.length > 0
  }

  static func isBlank(_ text: String) -> Bool {
    text.unicodeScalars.allSatisfy { CharacterSet.whitespacesAndNewlines.contains($0) }
  }

  static func beginning(
    at point: CGPoint,
    within selection: CGRect,
    color: InkColor,
    size: AnnotationStrokeWidth
  ) -> TextSession {
    let placed = RegionTextLayout.placement(at: point, within: selection)
    return TextSession(
      replacingID: nil,
      origin: placed.origin,
      wrapWidth: placed.wrapWidth,
      text: "",
      markedRange: notFound,
      selectedRange: NSRange(location: 0, length: 0),
      color: color,
      size: size,
      baseline: ""
    )
  }

  static func editing(_ item: AnnotationItem) -> TextSession? {
    guard case .text(let origin, let wrapWidth, let string, let color, let size) = item.kind else {
      return nil
    }
    return TextSession(
      replacingID: item.id,
      origin: origin,
      wrapWidth: wrapWidth,
      text: string,
      markedRange: notFound,
      selectedRange: NSRange(location: (string as NSString).length, length: 0),
      color: color,
      size: size,
      baseline: string
    )
  }

  mutating func revertToBaseline() {
    text = baseline
    markedRange = Self.notFound
    selectedRange = NSRange(location: (baseline as NSString).length, length: 0)
  }

  mutating func insert(_ raw: String, replacement: NSRange = Self.notFound) {
    let target = resolvedReplacement(replacement)
    let ns = text as NSString
    let clamped = Self.clamp(target, length: ns.length)
    text = ns.replacingCharacters(in: clamped, with: raw)
    selectedRange = NSRange(location: clamped.location + (raw as NSString).length, length: 0)
    markedRange = Self.notFound
  }

  mutating func setMarked(_ raw: String, selectionInMarked: NSRange, replacement: NSRange) {
    let target = resolvedReplacement(replacement)
    let ns = text as NSString
    let clamped = Self.clamp(target, length: ns.length)
    text = ns.replacingCharacters(in: clamped, with: raw)
    let markedLength = (raw as NSString).length
    if markedLength == 0 {
      markedRange = Self.notFound
      selectedRange = NSRange(location: clamped.location, length: 0)
      return
    }
    markedRange = NSRange(location: clamped.location, length: markedLength)
    let selectionLocation = min(max(selectionInMarked.location, 0), markedLength)
    let selectionLength = min(max(selectionInMarked.length, 0), markedLength - selectionLocation)
    selectedRange = NSRange(location: clamped.location + selectionLocation, length: selectionLength)
  }

  mutating func unmark() {
    markedRange = Self.notFound
  }

  mutating func deleteBackward() {
    let ns = text as NSString
    if selectedRange.length > 0 || hasMarkedText {
      let target = hasMarkedText && selectedRange.length == 0 ? markedRange : selectedRange
      let clamped = Self.clamp(target, length: ns.length)
      guard clamped.length > 0 else { return }
      text = ns.replacingCharacters(in: clamped, with: "")
      selectedRange = NSRange(location: clamped.location, length: 0)
      markedRange = Self.notFound
      return
    }
    let caret = min(selectedRange.location, ns.length)
    guard caret > 0 else { return }
    let character = ns.rangeOfComposedCharacterSequence(at: caret - 1)
    text = ns.replacingCharacters(in: character, with: "")
    selectedRange = NSRange(location: character.location, length: 0)
    markedRange = Self.notFound
  }

  mutating func deleteForward() {
    let ns = text as NSString
    if selectedRange.length > 0 || hasMarkedText {
      deleteBackward()
      return
    }
    let caret = min(selectedRange.location, ns.length)
    guard caret < ns.length else { return }
    let character = ns.rangeOfComposedCharacterSequence(at: caret)
    text = ns.replacingCharacters(in: character, with: "")
    selectedRange = NSRange(location: caret, length: 0)
    markedRange = Self.notFound
  }

  mutating func moveCaret(by delta: Int, extending: Bool = false) {
    unmark()
    let ns = text as NSString
    let anchor = extending ? selectedRange.location : selectedRange.location + selectedRange.length
    var caret = extending ? selectedRange.location + selectedRange.length : anchor
    let step = delta < 0 ? -1 : 1
    for _ in 0..<abs(delta) {
      if step < 0 {
        guard caret > 0 else { break }
        caret = ns.rangeOfComposedCharacterSequence(at: caret - 1).location
      } else {
        guard caret < ns.length else { break }
        let character = ns.rangeOfComposedCharacterSequence(at: caret)
        caret = character.location + character.length
      }
    }
    if extending {
      let start = min(anchor, caret)
      selectedRange = NSRange(location: start, length: abs(caret - anchor))
    } else {
      selectedRange = NSRange(location: caret, length: 0)
    }
  }

  mutating func moveToLineEdge(end: Bool) {
    unmark()
    let ns = text as NSString
    let caret = min(selectedRange.location, ns.length)
    let line = ns.lineRange(for: NSRange(location: caret, length: 0))
    let location = end ? max(line.location, NSMaxRange(line) - lineEndingLength(ns, line: line)) : line.location
    selectedRange = NSRange(location: location, length: 0)
  }

  func hitBounds() -> CGRect {
    let measured = RegionTextLayout.measure(text: text, wrapWidth: wrapWidth, size: size)
    let width = max(measured.width, text.isEmpty ? 8 : 1)
    let height = max(measured.height, RegionTextLayout.lineHeight(size))
    return CGRect(x: origin.x, y: origin.y, width: width, height: height)
  }

  private func resolvedReplacement(_ proposed: NSRange) -> NSRange {
    if proposed.location != NSNotFound {
      return proposed
    }
    if hasMarkedText {
      return markedRange
    }
    return selectedRange
  }

  private static func clamp(_ range: NSRange, length: Int) -> NSRange {
    if range.location == NSNotFound || length == 0 {
      return NSRange(location: 0, length: 0)
    }
    let location = min(max(range.location, 0), length)
    let span = min(max(range.length, 0), length - location)
    return NSRange(location: location, length: span)
  }

  private func lineEndingLength(_ ns: NSString, line: NSRange) -> Int {
    guard line.length > 0 else { return 0 }
    let last = ns.character(at: NSMaxRange(line) - 1)
    if last == 0x0A || last == 0x0D {
      return 1
    }
    return 0
  }
}

/// Core Text layout shared by the overlay preview and the sRGB export pass.
enum RegionTextLayout {
  static let minimumWrap: CGFloat = 120

  static func fontSize(_ size: AnnotationStrokeWidth) -> CGFloat {
    switch size {
    case .small: return 15
    case .medium: return 22
    case .large: return 32
    }
  }

  static func lineHeight(_ size: AnnotationStrokeWidth) -> CGFloat {
    let font = self.font(size)
    return ceil(CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font))
  }

  static func placement(at point: CGPoint, within selection: CGRect) -> (origin: CGPoint, wrapWidth: CGFloat) {
    let y = min(max(point.y, selection.minY), selection.maxY)
    let selectionWidth = max(selection.width, 1)
    if selectionWidth <= minimumWrap {
      return (CGPoint(x: selection.minX, y: y), selectionWidth)
    }
    let available = selection.maxX - point.x
    if available >= minimumWrap {
      return (CGPoint(x: point.x, y: y), available)
    }
    return (CGPoint(x: selection.maxX - minimumWrap, y: y), minimumWrap)
  }

  static func measure(text: String, wrapWidth: CGFloat, size: AnnotationStrokeWidth) -> CGSize {
    let heightFloor = lineHeight(size)
    guard !text.isEmpty else {
      return CGSize(width: 0, height: heightFloor)
    }
    guard let laid = makeFrame(text: text, wrapWidth: wrapWidth, size: size, color: InkColor.chalk.cgColor, marked: nil)
    else {
      return CGSize(width: min(wrapWidth, heightFloor), height: heightFloor)
    }
    return CGSize(width: min(max(laid.size.width, 1), wrapWidth), height: max(laid.size.height, heightFloor))
  }

  static func bounds(origin: CGPoint, wrapWidth: CGFloat, text: String, size: AnnotationStrokeWidth) -> CGRect {
    let measured = measure(text: text, wrapWidth: wrapWidth, size: size)
    return CGRect(x: origin.x, y: origin.y, width: max(measured.width, 1), height: max(measured.height, 1))
  }

  /// Draws in a y-down context, which is what the flipped overlay and the export
  /// compositor both provide.
  static func draw(
    text: String,
    origin: CGPoint,
    wrapWidth: CGFloat,
    size: AnnotationStrokeWidth,
    color: CGColor,
    marked: NSRange?,
    selection: NSRange?,
    showCaret: Bool,
    in ctx: CGContext
  ) {
    let measured = measure(text: text, wrapWidth: wrapWidth, size: size)
    let boxHeight = max(measured.height, lineHeight(size))
    let boxWidth = max(wrapWidth, 1)
    ctx.saveGState()
    ctx.textMatrix = .identity
    ctx.translateBy(x: origin.x, y: origin.y + boxHeight)
    ctx.scaleBy(x: 1, y: -1)

    if let laid = makeFrame(text: text, wrapWidth: boxWidth, size: size, color: color, marked: marked),
      let frame = laid.frame
    {
      if let selection, selection.length > 0 {
        drawSelection(selection, in: frame, context: ctx)
      }
      CTFrameDraw(frame, ctx)
      if showCaret, selection?.length ?? 0 == 0 {
        let caret = min(max((selection?.location ?? (text as NSString).length), 0), (text as NSString).length)
        drawCaret(at: caret, in: frame, color: color, context: ctx)
      }
    } else if showCaret {
      ctx.setFillColor(color)
      ctx.fill(CGRect(x: 0, y: 0, width: 1, height: boxHeight))
    }
    ctx.restoreGState()
  }

  static func draw(_ kind: AnnotationKind, in ctx: CGContext, showCaret: Bool) {
    guard case .text(let origin, let wrapWidth, let string, let color, let size) = kind else { return }
    draw(
      text: string,
      origin: origin,
      wrapWidth: wrapWidth,
      size: size,
      color: color.cgColor,
      marked: nil,
      selection: nil,
      showCaret: showCaret,
      in: ctx
    )
  }

  static func draw(_ session: TextSession, in ctx: CGContext) {
    draw(
      text: session.text,
      origin: session.origin,
      wrapWidth: session.wrapWidth,
      size: session.size,
      color: session.color.cgColor,
      marked: session.hasMarkedText ? session.markedRange : nil,
      selection: session.selectedRange,
      showCaret: true,
      in: ctx
    )
  }

  static func caretRect(in session: TextSession) -> CGRect {
    let measured = measure(text: session.text, wrapWidth: session.wrapWidth, size: session.size)
    let boxHeight = max(measured.height, lineHeight(session.size))
    guard !session.text.isEmpty,
      let laid = makeFrame(
        text: session.text,
        wrapWidth: max(session.wrapWidth, 1),
        size: session.size,
        color: session.color.cgColor,
        marked: session.hasMarkedText ? session.markedRange : nil
      ),
      let frame = laid.frame
    else {
      return CGRect(x: session.origin.x, y: session.origin.y, width: 1, height: boxHeight)
    }
    let caret = min(session.selectedRange.location, (session.text as NSString).length)
    guard let local = caretLocalRect(at: caret, in: frame) else {
      return CGRect(x: session.origin.x, y: session.origin.y, width: 1, height: boxHeight)
    }
    let visualTop = session.origin.y + (boxHeight - local.maxY)
    return CGRect(x: session.origin.x + local.minX, y: visualTop, width: max(local.width, 1), height: local.height)
  }

  static func utf16Index(at point: CGPoint, in session: TextSession) -> Int {
    let length = (session.text as NSString).length
    guard length > 0,
      let laid = makeFrame(
        text: session.text,
        wrapWidth: max(session.wrapWidth, 1),
        size: session.size,
        color: session.color.cgColor,
        marked: nil
      ),
      let frame = laid.frame
    else { return 0 }

    let lines = lines(in: frame)
    guard !lines.isEmpty else { return 0 }
    let boxHeight = max(laid.size.height, lineHeight(session.size))
    let localX = point.x - session.origin.x
    let localYUp = boxHeight - (point.y - session.origin.y)
    var origins = [CGPoint](repeating: .zero, count: lines.count)
    CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

    var chosen = lines.count - 1
    for index in lines.indices {
      var ascent: CGFloat = 0
      var descent: CGFloat = 0
      CTLineGetTypographicBounds(lines[index], &ascent, &descent, nil)
      let top = origins[index].y + ascent
      let bottom = origins[index].y - descent
      if localYUp <= top && localYUp >= bottom {
        chosen = index
        break
      }
      if localYUp > top {
        chosen = index
        break
      }
    }
    let index = CTLineGetStringIndexForPosition(lines[chosen], CGPoint(x: localX, y: 0))
    if index == kCFNotFound { return length }
    return min(max(index, 0), length)
  }

  // MARK: - Private

  private static func font(_ size: AnnotationStrokeWidth) -> CTFont {
    let points = fontSize(size)
    if let ui = CTFontCreateUIFontForLanguage(.system, points, nil) {
      return ui
    }
    return CTFontCreateWithName("Helvetica" as CFString, points, nil)
  }

  private struct LaidText {
    let frame: CTFrame?
    let size: CGSize
  }

  private static func makeFrame(
    text: String,
    wrapWidth: CGFloat,
    size: AnnotationStrokeWidth,
    color: CGColor,
    marked: NSRange?
  ) -> LaidText? {
    let font = self.font(size)
    let length = (text as NSString).length
    guard length > 0 else { return nil }
    let attributed = NSMutableAttributedString(string: text)
    let full = NSRange(location: 0, length: length)
    attributed.addAttribute(kCTFontAttributeName as NSAttributedString.Key, value: font, range: full)
    attributed.addAttribute(kCTForegroundColorAttributeName as NSAttributedString.Key, value: color, range: full)
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byWordWrapping
    attributed.addAttribute(.paragraphStyle, value: paragraph, range: full)
    if let marked, marked.location != NSNotFound, marked.length > 0, NSMaxRange(marked) <= length {
      attributed.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: marked)
    }

    let setter = CTFramesetterCreateWithAttributedString(attributed)
    var fit = CFRange()
    let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
      setter,
      CFRange(location: 0, length: length),
      nil,
      CGSize(width: max(wrapWidth, 1), height: CGFloat.greatestFiniteMagnitude),
      &fit
    )
    let box = CGSize(
      width: max(wrapWidth, 1),
      height: max(ceil(suggested.height), lineHeight(size))
    )
    let path = CGPath(rect: CGRect(origin: .zero, size: box), transform: nil)
    let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: length), path, nil)
    return LaidText(frame: frame, size: CGSize(width: ceil(suggested.width), height: box.height))
  }

  private static func lines(in frame: CTFrame) -> [CTLine] {
    CTFrameGetLines(frame) as? [CTLine] ?? []
  }

  private static func caretLocalRect(at caret: Int, in frame: CTFrame) -> CGRect? {
    let lineList = lines(in: frame)
    guard !lineList.isEmpty else { return nil }
    var origins = [CGPoint](repeating: .zero, count: lineList.count)
    CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
    for index in lineList.indices {
      let range = CTLineGetStringRange(lineList[index])
      let lineStart = range.location
      let lineEnd = range.location + range.length
      let isLast = index == lineList.count - 1
      let contains = caret >= lineStart && (caret < lineEnd || (caret == lineEnd && isLast))
      if !contains { continue }
      let x = CTLineGetOffsetForStringIndex(lineList[index], caret, nil)
      var ascent: CGFloat = 0
      var descent: CGFloat = 0
      CTLineGetTypographicBounds(lineList[index], &ascent, &descent, nil)
      let baseline = origins[index].y
      return CGRect(x: x, y: baseline - descent, width: 1, height: max(ascent + descent, 1))
    }
    return nil
  }

  private static func drawCaret(at caret: Int, in frame: CTFrame, color: CGColor, context ctx: CGContext) {
    guard let rect = caretLocalRect(at: caret, in: frame) else { return }
    ctx.setFillColor(color)
    ctx.fill(rect)
  }

  private static func drawSelection(_ selection: NSRange, in frame: CTFrame, context ctx: CGContext) {
    let lineList = lines(in: frame)
    guard !lineList.isEmpty else { return }
    var origins = [CGPoint](repeating: .zero, count: lineList.count)
    CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
    ctx.setFillColor(RegionTheme.accentBase.copy(alpha: 0.28) ?? RegionTheme.accentBase)
    let selectionEnd = selection.location + selection.length
    for index in lineList.indices {
      let range = CTLineGetStringRange(lineList[index])
      let lineStart = range.location
      let lineEnd = range.location + range.length
      let start = max(selection.location, lineStart)
      let end = min(selectionEnd, lineEnd)
      guard end > start else { continue }
      let x0 = CTLineGetOffsetForStringIndex(lineList[index], start, nil)
      let x1 = CTLineGetOffsetForStringIndex(lineList[index], end, nil)
      var ascent: CGFloat = 0
      var descent: CGFloat = 0
      CTLineGetTypographicBounds(lineList[index], &ascent, &descent, nil)
      let baseline = origins[index].y
      ctx.fill(
        CGRect(
          x: min(x0, x1),
          y: baseline - descent,
          width: max(abs(x1 - x0), 1),
          height: max(ascent + descent, 1)
        )
      )
    }
  }
}
