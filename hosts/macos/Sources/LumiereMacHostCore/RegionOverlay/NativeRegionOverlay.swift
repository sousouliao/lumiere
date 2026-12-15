import AppKit
import CoreGraphics

/// Selection payload returned when the user confirms a Region capture.
struct NativeRegionSelectionResult: Equatable, Sendable {
  let geometry: CaptureGeometry
  let annotations: RegionAnnotationSnapshot
}

/// Displays a frozen, full-pixel display image with window snapping, 8-way selection
/// adjustment, and native inline annotation tools without encoding across processes.
@MainActor
public final class NativeRegionOverlay {
  private var window: NativeRegionPanel?
  private var background: NSView?
  private var selectionView: NativeRegionSelectionView?
  private var pointerTimer: Timer?
  private var activationTimer: Timer?
  private var activationAttempts = 0
  private var screenChangeObserver: NSObjectProtocol?
  private var occlusionObserver: NSObjectProtocol?
  private var activeDisplayID: CGDirectDisplayID?
  private var activeDisplayFrame: NSRect?
  private var onDisplayChange: ((CGDirectDisplayID) -> Void)?
  private var onTopologyChange: (() -> Void)?

  public init() {}

  public func prewarm() {
    guard window == nil, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
    let panel = NativeRegionPanel(
      contentRect: screen.frame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false,
      screen: screen
    )
    panel.isOpaque = true
    panel.backgroundColor = .black
    panel.hasShadow = false
    panel.animationBehavior = .none
    panel.level = .screenSaver
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.acceptsMouseMovedEvents = true
    panel.appearance = NSAppearance(named: .darkAqua)
    let background = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
    background.wantsLayer = true
    panel.contentView = background
    panel.orderOut(nil)
    window = panel
    self.background = background
  }

  func present(
    image: CGImage,
    displayID: CGDirectDisplayID,
    logicalSize: LogicalSize,
    windowTargets: [CGRect],
    onDisplayChange: @escaping (CGDirectDisplayID) -> Void,
    onTopologyChange: @escaping () -> Void,
    onSelection: @escaping (NativeRegionSelectionResult?) -> Void,
    onOrdered: @escaping (ContinuousClock.Instant) -> Void,
    onVisible: @escaping (ContinuousClock.Instant) -> Void,
    onInteractive: @escaping (ContinuousClock.Instant) -> Void,
    onActivationFailure: @escaping (String) -> Void
  ) -> Bool {
    dismiss()
    guard let screen = NSScreen.screens.first(where: { screenDisplayID($0) == displayID }),
      screen.frame.width > 0, screen.frame.height > 0,
      image.width > 0, image.height > 0,
      abs(screen.frame.width - logicalSize.width) < 1,
      abs(screen.frame.height - logicalSize.height) < 1
    else { return false }

    prewarm()
    guard let panel = window, let background else { return false }
    panel.setFrame(screen.frame, display: false)
    background.frame = NSRect(origin: .zero, size: screen.frame.size)
    background.layer?.contents = image
    background.layer?.contentsGravity = .resize
    background.layer?.contentsScale = CGFloat(image.width) / screen.frame.width

    let selection = NativeRegionSelectionView(
      frame: background.bounds,
      logicalSize: logicalSize,
      windowTargets: windowTargets
    ) { [weak self] result in
      self?.dismiss()
      onSelection(result)
    }
    background.addSubview(selection)
    selectionView = selection
    panel.contentView = background
    panel.initialFirstResponder = selection

    activeDisplayID = displayID
    activeDisplayFrame = screen.frame
    self.onDisplayChange = onDisplayChange
    self.onTopologyChange = onTopologyChange

    occlusionObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didChangeOcclusionStateNotification,
      object: panel,
      queue: .main
    ) { [weak self, weak panel] _ in
      let observedAt = ContinuousClock.now
      MainActor.assumeIsolated {
        guard let self, let panel, panel.occlusionState.contains(.visible) else { return }
        self.removeOcclusionObserver()
        onVisible(observedAt)
      }
    }

    panel.orderFrontRegardless()
    panel.makeKey()
    guard panel.makeFirstResponder(selection) else {
      dismiss()
      return false
    }
    onOrdered(ContinuousClock.now)

    activationAttempts = 0
    activationTimer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) {
      [weak self, weak panel, weak selection] _ in
      MainActor.assumeIsolated {
        guard let self, let panel, let selection else { return }
        if panel.isKeyWindow && panel.firstResponder === selection {
          self.activationTimer?.invalidate()
          self.activationTimer = nil
          onInteractive(ContinuousClock.now)
        } else {
          self.activationAttempts += 1
          if self.activationAttempts >= 50 {
            let detail = "appActive=\(NSApp.isActive), windowKey=\(panel.isKeyWindow), responderReady=\(panel.firstResponder === selection)"
            self.dismiss()
            onActivationFailure(detail)
          }
        }
      }
    }

    pointerTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) {
      [weak self] _ in
      MainActor.assumeIsolated { self?.checkPointerDisplay() }
    }

    screenChangeObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.checkDisplayTopology() }
    }
    return true
  }

  public func dismiss() {
    pointerTimer?.invalidate()
    pointerTimer = nil
    activationTimer?.invalidate()
    activationTimer = nil
    if let screenChangeObserver { NotificationCenter.default.removeObserver(screenChangeObserver) }
    screenChangeObserver = nil
    removeOcclusionObserver()
    activeDisplayID = nil
    activeDisplayFrame = nil
    onDisplayChange = nil
    onTopologyChange = nil
    selectionView = nil
    window?.orderOut(nil)
    background?.subviews.forEach { $0.removeFromSuperview() }
    background?.layer?.contents = nil
  }

  public func dispose() {
    dismiss()
    window?.close()
    window = nil
    background = nil
  }

  private func removeOcclusionObserver() {
    if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
    occlusionObserver = nil
  }

  private func checkPointerDisplay() {
    // Lock the active display once a selection or window lock is active (ADR 0023).
    guard selectionView?.allowsDisplaySwitching != false else { return }
    guard let activeDisplayID,
      let nextScreen = NSScreen.screens.first(where: {
        NSMouseInRect(NSEvent.mouseLocation, $0.frame, false)
      }),
      let nextDisplayID = screenDisplayID(nextScreen),
      nextDisplayID != activeDisplayID
    else { return }
    let callback = onDisplayChange
    dismiss()
    callback?(nextDisplayID)
  }

  private func checkDisplayTopology() {
    guard let activeDisplayID, let activeDisplayFrame else { return }
    guard let screen = NSScreen.screens.first(where: { screenDisplayID($0) == activeDisplayID }),
      screen.frame == activeDisplayFrame
    else {
      let callback = onTopologyChange
      dismiss()
      callback?()
      return
    }
  }

  private func screenDisplayID(_ screen: NSScreen) -> CGDirectDisplayID? {
    screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
  }
}

private final class NativeRegionPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}

// MARK: - Interactive Selection & Annotation View

@MainActor
private final class NativeRegionSelectionView: NSView {
  private enum DragInteraction {
    case creatingSelection(anchor: CGPoint, candidateWindow: CGRect?)
    case resizingSelection(handle: SelectionHandle, original: CGRect)
    case movingSelection(anchor: CGPoint, original: CGRect)
    case drawingAnnotation(tool: AnnotationTool, anchor: CGPoint, points: [CGPoint])
    case movingAnnotation(id: UInt64, anchor: CGPoint, original: AnnotationKind, didCheckpoint: Bool)
    case resizingAnnotation(id: UInt64, handle: AnnotationHandle, original: AnnotationKind, didCheckpoint: Bool)
    case pressingToolbar(hit: ToolbarHit)
  }

  private static let clickDragThreshold: CGFloat = 4

  private let logicalSize: LogicalSize
  private let windowTargets: [CGRect]
  private let onFinish: (NativeRegionSelectionResult?) -> Void

  private var pointer: CGPoint?
  private var hoveredWindow: CGRect?
  private var selection: CGRect?
  private var isSelectionReady = false
  private var store = AnnotationStore()
  private var toolbarState = ToolbarState()
  private var draftAnnotation: AnnotationKind?
  private var textSession: TextSession?
  private var interaction: DragInteraction?
  private var finished = false

  var allowsDisplaySwitching: Bool {
    !isSelectionReady && interaction == nil
  }

  init(
    frame: NSRect,
    logicalSize: LogicalSize,
    windowTargets: [CGRect],
    onFinish: @escaping (NativeRegionSelectionResult?) -> Void
  ) {
    self.logicalSize = logicalSize
    self.windowTargets = windowTargets
    self.onFinish = onFinish
    super.init(frame: frame)
  }

  required init?(coder: NSCoder) { nil }
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }

  // MARK: - Mouse Input

  override func mouseMoved(with event: NSEvent) {
    let pt = localPoint(event)
    pointer = pt

    if isSelectionReady, let layout = currentToolbarLayout() {
      let nextHover = layout.hitTest(pt)
      if toolbarState.hovered != nextHover {
        toolbarState.hovered = nextHover
        needsDisplay = true
      }
      updateCursor(at: pt, toolbarLayout: layout)
      return
    }

    if !isSelectionReady {
      let nextWindow = RegionWindowTargets.hitTest(at: pt, in: windowTargets)
      if hoveredWindow != nextWindow {
        hoveredWindow = nextWindow
      }
      NSCursor.crosshair.set()
      needsDisplay = true
    }
  }

  override func mouseDown(with event: NSEvent) {
    let pt = localPoint(event)
    pointer = pt

    if isSelectionReady, let selection {
      // 1. Floating toolbar hit takes highest priority.
      if let layout = currentToolbarLayout(), let hit = layout.hitTest(pt) {
        if textSession != nil {
          switch hit {
          case .colorSwatch, .strokeWidth, .undo, .redo:
            break
          default:
            endTextSession(commit: true)
          }
        }
        toolbarState.pressed = hit
        toolbarState.hovered = hit
        interaction = .pressingToolbar(hit: hit)
        needsDisplay = true
        return
      }

      if let session = textSession, session.hitBounds().contains(pt) {
        var editing = session
        editing.unmark()
        editing.selectedRange = NSRange(
          location: RegionTextLayout.utf16Index(at: pt, in: editing),
          length: 0
        )
        textSession = editing
        inputContext?.invalidateCharacterCoordinates()
        needsDisplay = true
        return
      }
      if textSession != nil {
        endTextSession(commit: true)
      }

      // 2. Text is a click, not a drag. Other drawing tools still drag inside the selection.
      if toolbarState.tool == .text {
        guard selection.contains(pt) else { return }
        if let item = store.hitTextItem(at: pt), let session = TextSession.editing(item) {
          beginTextSession(session)
        } else {
          beginTextSession(
            TextSession.beginning(
              at: RegionGeometry.clampPoint(pt, to: selection),
              within: selection,
              color: toolbarState.color,
              size: toolbarState.width
            )
          )
        }
        return
      }

      if toolbarState.tool != .select {
        if selection.contains(pt) {
          store.select(nil)
          let clamped = RegionGeometry.clampPoint(pt, to: selection)
          interaction = .drawingAnnotation(tool: toolbarState.tool, anchor: clamped, points: [clamped])
          draftAnnotation = makeDraft(tool: toolbarState.tool, anchor: clamped, current: clamped, points: [clamped])
          needsDisplay = true
        }
        return
      }

      // 3. Double-click edits text. Double-clicking empty selection space commits capture.
      if event.clickCount >= 2, selection.contains(pt) {
        if let item = store.hitTextItem(at: pt), let session = TextSession.editing(item) {
          beginTextSession(session)
          return
        }
        if store.hitTestItem(at: pt) == nil {
          commitSelection()
          return
        }
      }

      // 4. Selected annotation handles take priority over selection handles.
      if let selectedID = store.selectedID,
        let selectedItem = store.selectedItem,
        let handle = store.hitTestSelectedHandle(at: pt)
      {
        interaction = .resizingAnnotation(
          id: selectedID,
          handle: handle,
          original: selectedItem.kind,
          didCheckpoint: false
        )
        return
      }

      // 5. Selection 8-way resize handles.
      if store.selectedID == nil, let handle = RegionGeometry.hitTestHandle(at: pt, in: selection) {
        interaction = .resizingSelection(handle: handle, original: selection)
        return
      }

      // 6. Existing annotation hit inside selection.
      if selection.contains(pt), let hitID = store.hitTestItem(at: pt),
        let item = store.items.first(where: { $0.id == hitID })
      {
        store.select(hitID)
        interaction = .movingAnnotation(
          id: hitID,
          anchor: pt,
          original: item.kind,
          didCheckpoint: false
        )
        needsDisplay = true
        return
      }

      // 7. Dragging empty space inside selection translates the selection.
      if selection.contains(pt) {
        if store.selectedID != nil {
          store.select(nil)
          needsDisplay = true
        }
        interaction = .movingSelection(anchor: pt, original: selection)
        return
      }

      // Clicking outside the selection clears annotation selection.
      if store.selectedID != nil {
        store.select(nil)
        needsDisplay = true
      }
      return
    }

    // Browsing state: start either a window-lock click or a freehand selection drag.
    let candidate = RegionWindowTargets.hitTest(at: pt, in: windowTargets)
    hoveredWindow = candidate
    selection = nil
    interaction = .creatingSelection(anchor: pt, candidateWindow: candidate)
    needsDisplay = true
  }

  override func mouseDragged(with event: NSEvent) {
    let pt = localPoint(event)
    pointer = pt
    guard let active = interaction else { return }

    switch active {
    case .creatingSelection(let anchor, _):
      if hypot(pt.x - anchor.x, pt.y - anchor.y) >= Self.clickDragThreshold {
        hoveredWindow = nil
        selection = RegionGeometry.normalizedRect(from: anchor, to: pt, clampedTo: bounds)
        needsDisplay = true
      }

    case .resizingSelection(let handle, let original):
      selection = RegionGeometry.resize(rect: original, handle: handle, to: pt, within: bounds)
      needsDisplay = true

    case .movingSelection(let anchor, let original):
      let delta = CGPoint(x: pt.x - anchor.x, y: pt.y - anchor.y)
      selection = RegionGeometry.translate(rect: original, by: delta, within: bounds)
      needsDisplay = true

    case .drawingAnnotation(let tool, let anchor, var points):
      guard let selection else { return }
      let clamped = RegionGeometry.clampPoint(pt, to: selection)
      if tool == .freehand {
        if let last = points.last, hypot(clamped.x - last.x, clamped.y - last.y) >= 2 {
          points.append(clamped)
          interaction = .drawingAnnotation(tool: tool, anchor: anchor, points: points)
        }
      }
      draftAnnotation = makeDraft(tool: tool, anchor: anchor, current: clamped, points: points)
      needsDisplay = true

    case .movingAnnotation(let id, let anchor, let original, let didCheckpoint):
      guard let selection else { return }
      let delta = CGPoint(x: pt.x - anchor.x, y: pt.y - anchor.y)
      let moved = AnnotationStore.translated(original, by: delta, within: selection)
      guard moved != original else { return }
      if !didCheckpoint {
        store.pushUndoCheckpoint()
        interaction = .movingAnnotation(id: id, anchor: anchor, original: original, didCheckpoint: true)
      }
      store.updateItem(id: id, kind: moved)
      needsDisplay = true

    case .resizingAnnotation(let id, let handle, let original, let didCheckpoint):
      guard let selection else { return }
      let resized = AnnotationStore.resized(original, handle: handle, to: pt, within: selection)
      guard resized != original else { return }
      if !didCheckpoint {
        store.pushUndoCheckpoint()
        interaction = .resizingAnnotation(id: id, handle: handle, original: original, didCheckpoint: true)
      }
      store.updateItem(id: id, kind: resized)
      needsDisplay = true

    case .pressingToolbar:
      if let layout = currentToolbarLayout() {
        toolbarState.hovered = layout.hitTest(pt)
        needsDisplay = true
      }
    }
  }

  override func mouseUp(with event: NSEvent) {
    let pt = localPoint(event)
    pointer = pt
    guard let active = interaction else { return }
    interaction = nil

    switch active {
    case .creatingSelection(let anchor, let candidateWindow):
      let movedDistance = hypot(pt.x - anchor.x, pt.y - anchor.y)
      if movedDistance < Self.clickDragThreshold {
        if let snapped = candidateWindow, RegionGeometry.isValidSelection(snapped, within: bounds) {
          selection = snapped
          isSelectionReady = true
          hoveredWindow = nil
        } else {
          selection = nil
          isSelectionReady = false
        }
      } else {
        let dragged = RegionGeometry.normalizedRect(from: anchor, to: pt, clampedTo: bounds)
        if RegionGeometry.isValidSelection(dragged, within: bounds) {
          selection = dragged
          isSelectionReady = true
          hoveredWindow = nil
        } else {
          selection = nil
          isSelectionReady = false
        }
      }
      needsDisplay = true

    case .resizingSelection, .movingSelection, .movingAnnotation, .resizingAnnotation:
      needsDisplay = true

    case .drawingAnnotation:
      if let draft = draftAnnotation, AnnotationStore.isValidDraft(draft) {
        store.add(draft)
      }
      draftAnnotation = nil
      needsDisplay = true

    case .pressingToolbar(let pressedHit):
      toolbarState.pressed = nil
      if let layout = currentToolbarLayout(), layout.hitTest(pt) == pressedHit {
        handleToolbarAction(pressedHit)
      }
      needsDisplay = true
    }

    updateCursor(at: pt, toolbarLayout: currentToolbarLayout())
  }

  override func rightMouseDown(with event: NSEvent) {
    cancelOverlay()
  }

  // MARK: - Keyboard Shortcuts

  override func keyDown(with event: NSEvent) {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    let isCommandOrControl = flags.contains(.command) || flags.contains(.control)
    let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

    // Escape: leave the text session first, then step back from a selection or tool.
    if event.keyCode == 53 {
      if textSession != nil {
        finishTextSessionFromEscape()
        needsDisplay = true
        return
      }
      if store.selectedID != nil {
        store.select(nil)
        needsDisplay = true
      } else if toolbarState.tool != .select {
        toolbarState.setTool(.select)
        needsDisplay = true
      } else {
        cancelOverlay()
      }
      return
    }

    if textSession != nil {
      handleTextKey(event)
      return
    }

    guard isSelectionReady else {
      super.keyDown(with: event)
      return
    }

    // Enter / Return commits capture.
    if event.keyCode == 36 || event.keyCode == 76 {
      commitSelection()
      return
    }

    // Delete / Backspace removes the selected annotation.
    if event.keyCode == 51 || event.keyCode == 117 {
      if store.deleteSelected() {
        needsDisplay = true
      }
      return
    }

    if isCommandOrControl {
      switch chars {
      case "c":
        commitSelection()
        return
      case "z":
        let changed = flags.contains(.shift) ? store.redo() : store.undo()
        if changed { needsDisplay = true }
        return
      case "y":
        if store.redo() { needsDisplay = true }
        return
      default:
        break
      }
    }

    if flags.isEmpty {
      switch chars {
      case "v":
        toolbarState.setTool(.select)
        needsDisplay = true
        return
      case "r":
        toolbarState.setTool(.rect)
        needsDisplay = true
        return
      case "h":
        toolbarState.setTool(.spotlight)
        needsDisplay = true
        return
      case "l":
        toolbarState.setTool(.line)
        needsDisplay = true
        return
      case "a":
        toolbarState.setTool(.arrow)
        needsDisplay = true
        return
      case "p":
        toolbarState.setTool(.freehand)
        needsDisplay = true
        return
      case "t":
        toolbarState.setTool(.text)
        needsDisplay = true
        return
      default:
        break
      }
    }

    super.keyDown(with: event)
  }

  // MARK: - Drawing

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }

    RegionRenderer.drawOverlay(
      in: ctx,
      state: RegionRenderer.OverlayRenderState(
        bounds: bounds,
        logicalSize: logicalSize,
        pointer: pointer,
        hoveredWindow: hoveredWindow,
        selection: selection,
        isSelectionReady: isSelectionReady,
        store: store,
        draftAnnotation: draftAnnotation,
        textSession: textSession,
        toolbarState: toolbarState,
        toolbarLayout: currentToolbarLayout()
      )
    )
  }

  // MARK: - Private Helpers

  private func currentToolbarLayout() -> ToolbarLayout? {
    guard isSelectionReady, let selection else { return nil }
    return ToolbarLayout.compute(
      selection: selection,
      screenBounds: bounds,
      state: toolbarState,
      store: store
    )
  }

  private func handleToolbarAction(_ hit: ToolbarHit) {
    switch hit {
    case .tool(let tool):
      endTextSession(commit: true)
      toolbarState.setTool(tool)
      store.select(nil)
    case .attributeToggle:
      toolbarState.subbarOpen.toggle()
    case .undo:
      if textSession != nil {
        textSession?.revertToBaseline()
      } else {
        _ = store.undo()
      }
    case .redo:
      if textSession == nil {
        _ = store.redo()
      }
    case .cancel:
      cancelOverlay()
    case .confirm:
      commitSelection()
    case .colorSwatch(let color):
      toolbarState.color = color
      if textSession != nil {
        textSession?.color = color
      } else {
        store.applyColorToSelected(color)
      }
    case .strokeWidth(let width):
      toolbarState.width = width
      if textSession != nil {
        textSession?.size = width
      } else {
        store.applyWidthToSelected(width)
      }
    case .spotlightDim(let dim):
      store.setSpotlightDim(dim)
    case .clearSpotlights:
      _ = store.clearSpotlights()
    case .barBody:
      break
    }
  }

  private func makeDraft(
    tool: AnnotationTool,
    anchor: CGPoint,
    current: CGPoint,
    points: [CGPoint]
  ) -> AnnotationKind? {
    guard let selection else { return nil }
    switch tool {
    case .rect:
      return .rect(
        rect: RegionGeometry.normalizedRect(from: anchor, to: current, clampedTo: selection),
        color: toolbarState.color,
        width: toolbarState.width
      )
    case .spotlight:
      return .spotlight(
        rect: RegionGeometry.normalizedRect(from: anchor, to: current, clampedTo: selection)
      )
    case .line:
      return .line(
        start: anchor,
        end: current,
        color: toolbarState.color,
        width: toolbarState.width
      )
    case .arrow:
      return .arrow(
        start: anchor,
        end: current,
        color: toolbarState.color,
        width: toolbarState.width
      )
    case .freehand:
      return .freehand(
        points: points,
        color: toolbarState.color,
        width: toolbarState.width
      )
    case .select, .text:
      return nil
    }
  }

  private func beginTextSession(_ session: TextSession) {
    textSession = session
    if let id = session.replacingID {
      store.select(id)
    } else {
      store.select(nil)
    }
    toolbarState.subbarOpen = true
    inputContext?.invalidateCharacterCoordinates()
    needsDisplay = true
  }

  /// Escape restores an edit of existing text. A new session is committed, and
  /// blank text is discarded by `commitText`.
  private func finishTextSessionFromEscape() {
    let editingExisting = textSession?.replacingID != nil
    endTextSession(commit: !editingExisting)
  }

  private func endTextSession(commit: Bool) {
    guard let session = textSession else { return }
    textSession = nil
    guard commit else { return }
    _ = store.commitText(
      replacingID: session.replacingID,
      origin: session.origin,
      wrapWidth: session.wrapWidth,
      string: session.text,
      color: session.color,
      width: session.size
    )
  }

  private func handleTextKey(_ event: NSEvent) {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    let command = flags.contains(.command) || flags.contains(.control)
    let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
    if command && (event.keyCode == 36 || event.keyCode == 76) {
      endTextSession(commit: true)
      commitSelection()
      return
    }
    if command && chars == "z" {
      if !flags.contains(.shift) {
        textSession?.revertToBaseline()
        inputContext?.invalidateCharacterCoordinates()
        needsDisplay = true
      }
      return
    }
    interpretKeyEvents([event])
    inputContext?.invalidateCharacterCoordinates()
    needsDisplay = true
  }

  override func doCommand(by selector: Selector) {
    guard textSession != nil else {
      super.doCommand(by: selector)
      return
    }
    switch selector {
    case #selector(insertNewline(_:)), #selector(insertNewlineIgnoringFieldEditor(_:)):
      textSession?.insert("\n")
    case #selector(deleteBackward(_:)):
      textSession?.deleteBackward()
    case #selector(deleteForward(_:)):
      textSession?.deleteForward()
    case #selector(moveLeft(_:)):
      textSession?.moveCaret(by: -1)
    case #selector(moveRight(_:)):
      textSession?.moveCaret(by: 1)
    case #selector(moveLeftAndModifySelection(_:)):
      textSession?.moveCaret(by: -1, extending: true)
    case #selector(moveRightAndModifySelection(_:)):
      textSession?.moveCaret(by: 1, extending: true)
    case #selector(moveUp(_:)):
      moveTextCaretVertically(direction: -1)
    case #selector(moveDown(_:)):
      moveTextCaretVertically(direction: 1)
    case #selector(moveToBeginningOfLine(_:)), #selector(moveToLeftEndOfLine(_:)):
      textSession?.moveToLineEdge(end: false)
    case #selector(moveToEndOfLine(_:)), #selector(moveToRightEndOfLine(_:)):
      textSession?.moveToLineEdge(end: true)
    case #selector(cancelOperation(_:)):
      endTextSession(commit: false)
    case #selector(copy(_:)):
      copyTextSelection()
    case #selector(paste(_:)):
      if let pasted = NSPasteboard.general.string(forType: .string) {
        textSession?.insert(pasted)
      }
    case #selector(selectAll(_:)):
      let length = (textSession?.text as NSString?)?.length ?? 0
      textSession?.selectedRange = NSRange(location: 0, length: length)
    default:
      break
    }
    inputContext?.invalidateCharacterCoordinates()
    needsDisplay = true
  }

  private func moveTextCaretVertically(direction: CGFloat) {
    guard let session = textSession else { return }
    let caret = RegionTextLayout.caretRect(in: session)
    let point = CGPoint(
      x: caret.midX,
      y: direction < 0 ? caret.minY - 2 : caret.maxY + 2
    )
    let index = RegionTextLayout.utf16Index(at: point, in: session)
    textSession?.unmark()
    textSession?.selectedRange = NSRange(location: index, length: 0)
  }

  @objc func copy(_ sender: Any?) {
    guard textSession != nil else { return }
    copyTextSelection()
  }

  @objc func paste(_ sender: Any?) {
    guard textSession != nil, let pasted = NSPasteboard.general.string(forType: .string) else { return }
    textSession?.insert(pasted)
    inputContext?.invalidateCharacterCoordinates()
    needsDisplay = true
  }

  fileprivate func copyTextSelection() {
    guard let session = textSession else { return }
    let ns = session.text as NSString
    let range = session.selectedRange.length > 0
      ? session.selectedRange
      : NSRange(location: 0, length: ns.length)
    guard range.length > 0, NSMaxRange(range) <= ns.length else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(ns.substring(with: range), forType: .string)
  }

  private func updateCursor(at point: CGPoint, toolbarLayout: ToolbarLayout?) {
    if let toolbarLayout, toolbarLayout.contains(point) {
      NSCursor.arrow.set()
      return
    }
    guard isSelectionReady, let selection else {
      NSCursor.crosshair.set()
      return
    }
    if toolbarState.tool == .text || textSession != nil {
      let inSession = textSession?.hitBounds().contains(point) == true
      let inSelection = selection.contains(point)
      (inSession || inSelection ? NSCursor.iBeam : NSCursor.arrow).set()
      return
    }
    if toolbarState.tool != .select {
      (selection.contains(point) ? NSCursor.crosshair : NSCursor.arrow).set()
      return
    }
    if store.hitTextItem(at: point) != nil {
      NSCursor.iBeam.set()
      return
    }
    if store.hitTestSelectedHandle(at: point) != nil {
      NSCursor.crosshair.set()
      return
    }
    if store.selectedID == nil, let handle = RegionGeometry.hitTestHandle(at: point, in: selection) {
      switch handle {
      case .left, .right:
        NSCursor.resizeLeftRight.set()
      case .top, .bottom:
        NSCursor.resizeUpDown.set()
      case .topLeft, .topRight, .bottomLeft, .bottomRight:
        NSCursor.crosshair.set()
      }
      return
    }
    if selection.contains(point) {
      NSCursor.openHand.set()
    } else {
      NSCursor.arrow.set()
    }
  }

  private func commitSelection() {
    endTextSession(commit: true)
    guard !finished else { return }
    guard let rect = selection,
      let geometry = NativeRegionSelectionGeometry.project(
        rect: rect,
        viewSize: bounds.size,
        logicalSize: logicalSize
      )
    else {
      cancelOverlay()
      return
    }
    finished = true
    NSCursor.arrow.set()
    onFinish(NativeRegionSelectionResult(geometry: geometry, annotations: store.snapshot))
  }

  private func cancelOverlay() {
    guard !finished else { return }
    finished = true
    NSCursor.arrow.set()
    onFinish(nil)
  }

  private func localPoint(_ event: NSEvent) -> CGPoint {
    let pt = convert(event.locationInWindow, from: nil)
    return RegionGeometry.clampPoint(pt, to: bounds)
  }
}

extension NativeRegionSelectionView: @MainActor NSTextInputClient {
  func insertText(_ string: Any, replacementRange: NSRange) {
    guard textSession != nil else { return }
    textSession?.insert(Self.insertedString(string), replacement: replacementRange)
    noteTextChange()
  }

  func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
    guard textSession != nil else { return }
    textSession?.setMarked(
      Self.insertedString(string),
      selectionInMarked: selectedRange,
      replacement: replacementRange
    )
    noteTextChange()
  }

  func unmarkText() {
    textSession?.unmark()
    noteTextChange()
  }

  func selectedRange() -> NSRange {
    textSession?.selectedRange ?? TextSession.notFound
  }

  func markedRange() -> NSRange {
    guard let session = textSession, session.hasMarkedText else { return TextSession.notFound }
    return session.markedRange
  }

  func hasMarkedText() -> Bool {
    textSession?.hasMarkedText ?? false
  }

  func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
    guard let session = textSession else { return nil }
    let ns = session.text as NSString
    let location = min(max(range.location, 0), ns.length)
    let length = min(max(range.length, 0), ns.length - location)
    let clamped = NSRange(location: location, length: length)
    actualRange?.pointee = clamped
    let font = NSFont.systemFont(ofSize: RegionTextLayout.fontSize(session.size))
    return NSAttributedString(
      string: ns.substring(with: clamped),
      attributes: [
        .font: font,
        .foregroundColor: NSColor(cgColor: session.color.cgColor) ?? .labelColor,
      ]
    )
  }

  func validAttributesForMarkedText() -> [NSAttributedString.Key] {
    [.underlineStyle, .underlineColor, .foregroundColor, .backgroundColor]
  }

  func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
    guard let session = textSession else { return .zero }
    actualRange?.pointee = range
    var rect = RegionTextLayout.caretRect(in: session)
    if range.location != session.selectedRange.location, range.location != NSNotFound {
      var probe = session
      probe.selectedRange = NSRange(location: range.location, length: 0)
      rect = RegionTextLayout.caretRect(in: probe)
    }
    let inWindow = convert(rect, to: nil)
    return window?.convertToScreen(inWindow) ?? inWindow
  }

  func characterIndex(for point: NSPoint) -> Int {
    guard let session = textSession else { return 0 }
    let inWindow = window?.convertPoint(fromScreen: point) ?? point
    let local = convert(inWindow, from: nil)
    return RegionTextLayout.utf16Index(at: local, in: session)
  }

  private func noteTextChange() {
    inputContext?.invalidateCharacterCoordinates()
    needsDisplay = true
  }

  private static func insertedString(_ value: Any) -> String {
    if let text = value as? String { return text }
    if let text = value as? NSAttributedString { return text.string }
    return ""
  }
}
