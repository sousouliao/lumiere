import AppKit
import CoreGraphics

/// Design tokens mirrored from `apps/desktop/src/renderer/src/tokens.generated.css`
/// so the native macOS Region overlay matches Lumiere Dark and the Windows Direct2D overlay.
enum RegionTheme {
  static let srgbColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

  // MARK: - Surface & Chrome Colors

  static let outerDim = rgba(0, 0, 0, alpha: 0.55)
  static let barBackground = hex(0x1F1D1B, alpha: 0.96)
  static let subbarBackground = hex(0x292624, alpha: 0.96)
  static let surfaceHover = hex(0x322E2B, alpha: 1.0)
  static let borderDefault = hex(0x3C3733, alpha: 1.0)
  static let borderSubtle = hex(0x302C29, alpha: 1.0)

  // MARK: - Accent & Status

  static let accentBase = hex(0xE8665A, alpha: 1.0)
  static let accentHover = hex(0xEE776C, alpha: 1.0)
  static let accentPress = hex(0xD2564B, alpha: 1.0)
  static let accentTint = hex(0x3A2422, alpha: 1.0)
  static let accentBorder = hex(0x6E3A34, alpha: 1.0)
  static let caution = hex(0xD9A05B, alpha: 1.0)

  // MARK: - Text & Guides

  static let textPrimary = hex(0xF0EDE6, alpha: 1.0)
  static let textSecondary = hex(0xB3ACA3, alpha: 1.0)
  static let textDisabled = hex(0x5A544D, alpha: 1.0)
  static let textOnAccent = hex(0x241F1C, alpha: 1.0)
  static let crosshair = hex(0xE8665A, alpha: 0.65)
  static let spotlightGuide = hex(0xF0EDE6, alpha: 0.28)
  static let handleFill = hex(0xF0EDE6, alpha: 1.0)
  static let badgeBackground = hex(0x1F1D1B, alpha: 0.92)

  // MARK: - Geometry Constants

  static let minimumSelectionWidth: CGFloat = 32
  static let minimumSelectionHeight: CGFloat = 24
  static let handleVisualSize: CGFloat = 8
  static let handleHitRadius: CGFloat = 8
  static let barGap: CGFloat = 10
  static let barEdgeMargin: CGFloat = 12
  static let subbarGap: CGFloat = 8
  static let barCornerRadius: CGFloat = 10
  static let buttonCornerRadius: CGFloat = 6

  // MARK: - Color Helpers

  static func hex(_ value: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((value >> 16) & 0xFF) / 255.0
    let g = CGFloat((value >> 8) & 0xFF) / 255.0
    let b = CGFloat(value & 0xFF) / 255.0
    return rgba(r, g, b, alpha: alpha)
  }

  static func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, alpha: CGFloat) -> CGColor {
    CGColor(colorSpace: srgbColorSpace, components: [r, g, b, alpha])
      ?? CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
  }

  static func nsColor(_ cgColor: CGColor) -> NSColor {
    NSColor(cgColor: cgColor) ?? .white
  }
}
