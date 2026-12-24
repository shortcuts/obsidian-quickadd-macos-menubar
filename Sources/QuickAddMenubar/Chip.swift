import AppKit
import QuickAddCore

/// One destination in the prompt. It acts on mouse-down and never takes focus from the text.
final class Chip: NSButton {
  private var isSelected = false

  convenience init(title: String, selected: Bool, target: AnyObject, action: Selector) {
    self.init(title: title, target: target, action: action)
    isSelected = selected
    isBordered = false
    refusesFirstResponder = true
    sendAction(on: .leftMouseDown)
    lineBreakMode = .byTruncatingTail
    wantsLayer = true
    layer?.cornerRadius = 5
    // Color alone marks the selected chip on the screen, so VoiceOver needs the state.
    setAccessibilityRole(.radioButton)
    setAccessibilityValue(selected ? 1 : 0)
  }

  override var intrinsicContentSize: NSSize {
    let size = attributedTitle.size()
    return NSSize(width: ceil(size.width) + 14, height: ceil(size.height) + 4)
  }

  /// Resolves the colors here, because a layer color does not follow light and dark mode.
  func applyColors(in appearance: NSAppearance) {
    appearance.performAsCurrentDrawingAppearance {
      let fill = isSelected ? NSColor.selectedContentBackgroundColor : .quaternaryLabelColor
      layer?.backgroundColor = fill.cgColor
      attributedTitle = NSAttributedString(
        string: title,
        attributes: [
          .font: NSFont.systemFont(ofSize: 12, weight: .medium),
          .foregroundColor: isSelected ? readableTextColor(on: fill) : .secondaryLabelColor,
        ])
    }
    invalidateIntrinsicContentSize()
  }
}
