# 0025: Native Text Annotation

Date: 2026-12-15

Tracking: [GitHub Issue #39](https://github.com/sousouliao/lumiere/issues/39)

Status: Accepted for implementation.

## Decision

Text is the next inline annotation after the Phase-1 tools in
[ADR 0023](0023-native-region-selection-annotation.md). It stays inside the
resident native overlay on both hosts. There is no React editor and no child
text control on the Windows swap chain.

Toolbar order is `Rect`, `Spotlight`, `Line`, `Arrow`, `Freehand`, `Text`.
The shortcut is `T`. A click inside the selection starts a text session at that
point. A click on existing text edits that item. The system IME supplies
composed characters. Composition is drawn in the preview and is not part of the
annotation model.

The typeface is the platform UI font: the system font on macOS and Segoe UI on
Windows. The existing three stroke steps become type sizes of 15, 22, and 32
logical points. Ink colors fill the glyphs. Text does not grow resize handles.
Its wrap width is the distance from the caret to the selection's right edge,
at least 120 logical points, shifted left when the click is too close to that
edge. A selection narrower than 120 points uses the selection width. Moving text
keeps that wrap width and uses the existing bounds clamp.

`Enter` inserts a newline while a session is open. Clicking away, pressing
`Escape`, or leaving the tool ends the session. A new item that is only
whitespace is discarded. `Escape` during an edit of an existing item restores
the text from when the session opened. `Cmd/Ctrl+Z` during a session restores
that same starting text and does not push an annotation undo entry. Committing
a new or changed item is one undo step. Confirm, `Cmd/Ctrl+Enter`, and a
double-click on empty space in the select tool end the session before capture.

Export is unchanged except for the extra drawing pass. The frozen frame is
still converted with the fixed sRGB Visual Match path first. Committed text is
then filled, above vector strokes and clipped to the selection, by the same
layout used for the preview: Core Text on macOS and DirectWrite on Windows.
Text is sRGB ink. It does not change the underlying Visual Match pixels, and a
capture with no annotations still encodes the same PNG bytes.

Windows draws text with DirectWrite because the region window is a composition
surface. A child `EDIT` control would not show on that plate. The window
handles `WM_CHAR` and `WM_IME_COMPOSITION`, and places the composition window
at the caret.

## Rationale

- One layout path per platform keeps the preview and the PNG on the same
  glyphs, wrapping, and color.
- Reusing the ink swatches and the three size steps avoids a second attribute
  model.
- Keeping the session outside `AnnotationKind` means undo records a committed
  string, not each keystroke.

## Consequences

- macOS adopts `NSTextInputClient` only while a session is open.
- Windows text stores the pixel font size beside the three-step size so layout
  does not ask for DPI again.
- Windows IME placement and export appearance remain unverified until a Windows
  machine records them on Issue #39. macOS evidence does not close that gate.
