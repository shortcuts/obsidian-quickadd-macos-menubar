import AppKit

/// White, or black when white has a contrast under 4.5:1. The user picks the accent color, and
/// white on yellow is unreadable.
public func readableTextColor(on fill: NSColor) -> NSColor {
  guard let rgb = fill.usingColorSpace(.sRGB) else { return .white }
  func linear(_ value: CGFloat) -> CGFloat {
    value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
  }
  let luminance =
    0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
    + 0.0722 * linear(rgb.blueComponent)
  return 1.05 / (luminance + 0.05) < 4.5 ? .black : .white
}
