import AppKit
import Carbon.HIToolbox
import QuickAddCore

/// The floating prompt: destinations over one text field. It never activates the
/// app, so the window you were typing in keeps focus once the panel closes.
final class CapturePanel: NSPanel, NSTextViewDelegate, NSPopoverDelegate {
  /// `remind` is the due date when the reminder box is checked.
  var onSubmit: ((_ destination: Destination, _ text: String, _ remind: Date?) -> Void)?

  /// Lists the folders of the vault. The panel asks only when the user opens the folder menu.
  var folders: (() -> [String])?

  private let field = CaptureTextView()
  private let scroll = NSScrollView()
  private let placeholder = NSTextField(labelWithString: "Capture…")
  private lazy var fieldHeight = scroll.heightAnchor.constraint(equalToConstant: 0)
  private var screenHeight: CGFloat = 0
  private let chips = NSStackView()
  private let remindBox = NSButton()
  private let picker = NSDatePicker()
  private let calendar = NSDatePicker()
  private let calendarButton = NSButton()
  private let popover = NSPopover()
  private let reminder = NSStackView()
  private let warning = NSTextField(wrappingLabelWithString: "")
  private var problems: [String: String] = [:]
  private var favorites: [Destination] = []
  /// The choice that writes to a folder. Without it the folder chip stays out.
  private var sharedChoice: String?
  /// The picked folder, as a path that ends with `/`.
  private var folder: String?
  /// An index in `favorites`, or one past the end for the folder chip.
  private var selected = 0
  private var isFolderMenuOpen = false
  /// The panel width without its side insets.
  private let contentWidth: CGFloat = 484
  private let chipSpacing: CGFloat = 6

  init() {
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 520, height: 92),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    isFloatingPanel = true
    level = .floating
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    hidesOnDeactivate = false
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

    let background = NSVisualEffectView(frame: contentRect(forFrameRect: frame))
    background.material = .hudWindow
    background.state = .active
    background.wantsLayer = true
    background.layer?.cornerRadius = 14
    background.layer?.masksToBounds = true
    contentView = background

    chips.orientation = .vertical
    chips.alignment = .leading
    chips.spacing = chipSpacing

    field.isRichText = false
    field.allowsUndo = true
    field.drawsBackground = false
    field.font = captureFont
    field.textContainerInset = .zero
    // 2 pt matches the text inset of the placeholder label.
    field.textContainer?.lineFragmentPadding = 2
    field.autoresizingMask = .width
    field.isVerticallyResizable = true
    field.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    field.delegate = self
    placeholder.font = captureFont
    placeholder.textColor = .placeholderTextColor
    placeholder.sizeToFit()
    field.addSubview(placeholder)
    scroll.documentView = field
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true

    warning.font = .systemFont(ofSize: 12)
    warning.textColor = .systemOrange
    warning.preferredMaxLayoutWidth = contentWidth

    remindBox.setButtonType(.toggle)
    remindBox.isBordered = false
    remindBox.imagePosition = .imageLeading
    remindBox.contentTintColor = .secondaryLabelColor
    remindBox.image = NSImage(systemSymbolName: "bell", accessibilityDescription: nil)
    remindBox.alternateImage = NSImage(
      systemSymbolName: "bell.fill", accessibilityDescription: nil)
    let remindTitle = NSMutableAttributedString(
      string: " Remind me",
      attributes: [
        .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor,
      ])
    remindTitle.append(
      NSAttributedString(
        string: "  ⌘R",
        attributes: [
          .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.tertiaryLabelColor,
        ]))
    remindBox.attributedTitle = remindTitle
    remindBox.attributedAlternateTitle = remindTitle
    remindBox.setAccessibilityRole(.checkBox)
    remindBox.setAccessibilityLabel("Remind me")
    remindBox.target = self
    remindBox.action = #selector(remindToggled)
    picker.datePickerStyle = .textField
    picker.datePickerElements = [.yearMonthDay, .hourMinute]
    picker.controlSize = .small
    picker.target = self
    picker.action = #selector(pickerChanged)
    calendarButton.image = NSImage(
      systemSymbolName: "calendar", accessibilityDescription: "Choose date")
    calendarButton.bezelStyle = .inline
    calendarButton.isBordered = false
    calendarButton.target = self
    calendarButton.action = #selector(toggleCalendar)
    calendar.datePickerStyle = .clockAndCalendar
    calendar.datePickerElements = [.yearMonthDay, .hourMinute]
    calendar.target = self
    calendar.action = #selector(calendarChanged)
    let content = NSViewController()
    content.view = calendar
    popover.contentViewController = content
    popover.behavior = .transient
    popover.delegate = self
    for view in [remindBox, picker, calendarButton] { reminder.addArrangedSubview(view) }
    reminder.spacing = 10

    let stack = NSStackView(views: [chips, scroll, reminder, warning])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12
    stack.edgeInsets = NSEdgeInsets(top: 14, left: 18, bottom: 14, right: 18)
    stack.translatesAutoresizingMaskIntoConstraints = false
    background.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
      stack.topAnchor.constraint(equalTo: background.topAnchor),
      stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
      scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36),
      fieldHeight,
    ])
  }

  override var canBecomeKey: Bool { true }

  override func resignKey() {
    super.resignKey()
    // The calendar popover and the folder menu are part of the prompt.
    if popover.isShown || isFolderMenuOpen { return }
    orderOut(nil)
  }

  func popoverDidClose(_ notification: Notification) {
    if isKeyWindow { return }
    orderOut(nil)
  }

  func show(_ destinations: Destinations, problems: [String: String], last: String?) {
    // An unsent draft keeps its text, its destination and its reminder.
    let isDraft = !field.string.isEmpty
    let wanted = isDraft ? current?.id ?? last : last
    favorites = destinations.favorites
    sharedChoice = destinations.sharedChoice
    self.problems = problems
    folder = nil
    selected = favorites.firstIndex { $0.id == wanted } ?? 0
    if let wanted, wanted.hasSuffix("/"), sharedChoice != nil, current?.id != wanted {
      folder = wanted
      selected = favorites.count
    }
    popover.close()
    if !isDraft {
      remindBox.state = .off
      picker.isHidden = true
      calendarButton.isHidden = true
    }
    let now = Date()
    if !isDraft || picker.dateValue < now {
      // The next full hour is a sensible default and is never in the past.
      let hour = Calendar.current.dateInterval(of: .hour, for: now)?.end
      picker.dateValue = hour ?? now.addingTimeInterval(3600)
    }
    calendar.dateValue = picker.dateValue
    picker.minDate = now
    calendar.minDate = now

    // Open on the screen that holds the pointer: that is where the user is looking.
    let mouse = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? .main
    screenHeight = screen?.visibleFrame.height ?? 0
    refreshChips()
    fitField()
    if let area = screen?.visibleFrame {
      setFrameOrigin(
        NSPoint(x: area.midX - frame.width / 2, y: area.minY + area.height * 0.62))
    }
    makeKeyAndOrderFront(nil)
    makeFirstResponder(field)
  }

  /// Puts back text that could not be sent, unless the user already typed something new.
  func restore(_ text: String) {
    if field.string.isEmpty { field.string = text }
  }

  private var current: Destination? {
    if favorites.indices.contains(selected) { return favorites[selected] }
    guard let sharedChoice, let folder else { return nil }
    return Destination(choice: sharedChoice, path: folder)
  }

  private var chipCount: Int { favorites.count + (sharedChoice == nil ? 0 : 1) }

  private func refreshChips() {
    for row in chips.arrangedSubviews { row.removeFromSuperview() }
    var titles = favorites.map(\.title)
    if let sharedChoice {
      let picked = folder.map { Destination(choice: sharedChoice, path: $0).title }
      titles.append("\(picked ?? "Folder…") ▾")
    }
    var row: NSStackView?
    var used: CGFloat = 0
    for (index, title) in titles.enumerated() {
      let chip = Chip(
        title: title, selected: index == selected, target: self, action: #selector(chipPressed))
      chip.tag = index
      chip.applyColors(in: effectiveAppearance)
      let width = min(chip.intrinsicContentSize.width, contentWidth)
      chip.widthAnchor.constraint(lessThanOrEqualToConstant: contentWidth).isActive = true
      if row == nil || used + chipSpacing + width > contentWidth {
        row = NSStackView()
        row?.spacing = chipSpacing
        chips.addArrangedSubview(row!)
        used = -chipSpacing
      }
      row?.addArrangedSubview(chip)
      used += chipSpacing + width
    }
    let message = current.flatMap { problems[$0.choice] }
    warning.stringValue = message.map { "⚠ \($0)" } ?? ""
    warning.isHidden = message == nil
    fitPanel()
  }

  private func fitPanel() {
    // Grow downward: keep the top edge where it is.
    let height = (contentView?.subviews.first as? NSStackView)?.fittingSize.height ?? frame.height
    var next = frame
    next.origin.y += next.height - height
    next.size.height = height
    setFrame(next, display: true)
  }

  func textDidChange(_ notification: Notification) {
    fitField()
  }

  private func fitField() {
    placeholder.isHidden = !field.string.isEmpty
    guard let layout = field.layoutManager, let container = field.textContainer else { return }
    layout.ensureLayout(for: container)
    fieldHeight.constant = captureFieldHeight(
      content: layout.usedRect(for: container).height, screen: screenHeight)
    fitPanel()
    field.scrollRangeToVisible(field.selectedRange())
  }

  @objc private func remindToggled() {
    picker.isHidden = remindBox.state == .off
    calendarButton.isHidden = picker.isHidden
    fitPanel()
  }

  @objc private func pickerChanged() {
    calendar.dateValue = picker.dateValue
  }

  @objc private func calendarChanged() {
    picker.dateValue = calendar.dateValue
  }

  @objc private func toggleCalendar() {
    if popover.isShown {
      popover.close()
      makeFirstResponder(field)
    } else {
      calendar.dateValue = picker.dateValue
      popover.show(relativeTo: calendarButton.bounds, of: calendarButton, preferredEdge: .maxY)
    }
  }

  private func select(_ index: Int) {
    selected = index
    refreshChips()
  }

  private func cycle(_ step: Int) {
    select((selected + step + chipCount) % chipCount)
  }

  @objc private func chipPressed(_ sender: Chip) {
    if sender.tag == favorites.count { pickFolder() } else { select(sender.tag) }
  }

  private func pickFolder() {
    guard sharedChoice != nil else { return NSSound.beep() }
    let menu = NSMenu()
    for path in folders?() ?? [] {
      let parts = path.split(separator: "/")
      // The name alone, so that typing it in the open menu finds a nested folder too.
      let item = NSMenuItem(
        title: String(parts.last ?? ""), action: #selector(folderPicked), keyEquivalent: "")
      item.indentationLevel = parts.count - 1
      item.representedObject = path
      item.target = self
      item.state = path == folder ? .on : .off
      menu.addItem(item)
    }
    guard !menu.items.isEmpty else { return NSSound.beep() }
    select(favorites.count)
    contentView?.layoutSubtreeIfNeeded()
    guard let chip = chips.arrangedSubviews.last?.subviews.last else { return }
    isFolderMenuOpen = true
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: chip.bounds.height + 4), in: chip)
    isFolderMenuOpen = false
    if !isKeyWindow { return orderOut(nil) }
    makeFirstResponder(field)
  }

  @objc private func folderPicked(_ sender: NSMenuItem) {
    folder = sender.representedObject as? String
    refreshChips()
  }

  private func toggleReminder() {
    remindBox.state = remindBox.state == .on ? .off : .on
    remindToggled()
    makeFirstResponder(remindBox.state == .on ? picker : field)
  }

  /// Digit keys by position, so that they work on layouts where digits need Shift.
  private static let digitKeys = [
    kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7,
    kVK_ANSI_8, kVK_ANSI_9,
  ]

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard isCommandOnly(event.modifierFlags) else { return super.performKeyEquivalent(with: event) }
    if let index = Self.digitKeys.firstIndex(of: Int(event.keyCode)) {
      if favorites.indices.contains(index) { select(index) } else { NSSound.beep() }
      return true
    }
    switch event.charactersIgnoringModifiers?.lowercased() {
    case "o": pickFolder()
    case "r": toggleReminder()
    default: return super.performKeyEquivalent(with: event)
    }
    return true
  }

  override func sendEvent(_ event: NSEvent) {
    // The date field ignores Enter and Esc. They must work the same in the whole prompt.
    if event.type == .keyDown, firstResponder !== field {
      switch Int(event.keyCode) {
      case kVK_Return, kVK_ANSI_KeypadEnter: return submit()
      case kVK_Escape: return orderOut(nil)
      default: break
      }
    }
    super.sendEvent(event)
  }

  private func submit() {
    let text = field.string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    // The folder chip is selected, but no folder is picked yet.
    guard let destination = current else { return pickFolder() }
    orderOut(nil)
    field.string = ""
    field.undoManager?.removeAllActions()
    onSubmit?(destination, text, remindBox.state == .on ? picker.dateValue : nil)
  }

  func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(insertNewline(_:)):
      if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { return false }
      submit()
    case #selector(cancelOperation(_:)):
      orderOut(nil)
    case #selector(insertTab(_:)), #selector(moveDown(_:)):
      cycle(1)
    case #selector(insertBacktab(_:)), #selector(moveUp(_:)):
      cycle(-1)
    default:
      return false
    }
    return true
  }
}

/// Handles Cmd+V itself, to paste files as paths and to work while Caps Lock is on.
private final class CaptureTextView: NSTextView {
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard isCommandOnly(event.modifierFlags),
      event.charactersIgnoringModifiers == "v", window?.firstResponder === self
    else { return super.performKeyEquivalent(with: event) }
    let urls =
      NSPasteboard.general.readObjects(
        forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    let paths = pastePaths(urls)
    if paths.isEmpty {
      pasteAsPlainText(nil)
    } else {
      insertText(paths, replacementRange: selectedRange())
    }
    return true
  }
}
