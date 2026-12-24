import AppKit
import Carbon.HIToolbox
import QuickAddCore
import ServiceManagement

/// A scroll view shows the bottom of its content first, unless the content is flipped.
private final class FlippedStackView: NSStackView {
  override var isFlipped: Bool { true }
}

/// Edits `config.toml` through native controls. The hotkey modifiers stay hidden: the user
/// presses the whole shortcut and the recorder keeps both parts.
final class SettingsWindow: NSWindowController, NSWindowDelegate {
  var onSave: (() -> Void)?
  var onError: ((Error) -> Void)?
  /// Carbon swallows the saved shortcut before the recorder sees it, so the owner must
  /// unregister the hotkey while recording.
  var onRecording: ((Bool) -> Void)?

  private let vaultPopUp = NSPopUpButton()
  private let variableField = NSTextField()
  private let reminderListField = NSTextField()
  private let hotKeyButton = NSButton()
  private let choicesStack = FlippedStackView()
  private let choicesScroll = NSScrollView()
  private lazy var choicesHeight = choicesScroll.heightAnchor.constraint(equalToConstant: 0)
  private let loginBox = NSButton(checkboxWithTitle: "Launch at login", target: nil, action: nil)
  private var keyCode = Config.default.keyCode
  private var modifiers = Config.default.modifiers
  private var recorder: Any?
  /// The `choices` setting of the selected vault. A new vault starts without one.
  private var savedChoices: [String]?
  private var choiceBoxes: [NSButton] = []
  private var favoriteBoxes: [NSButton] = []
  private let addButton = NSButton()
  private let favoritesHint = NSTextField(
    wrappingLabelWithString:
      "To add notes and folders, create a QuickAdd Capture choice with the target {{VALUE:target}}."
  )

  private static let openVaultTitle = "Vault open in Obsidian"

  init() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 420, height: 100),
      styleMask: [.titled, .closable], backing: .buffered, defer: true)
    window.title = "QuickAdd Settings"
    window.isReleasedWhenClosed = false
    super.init(window: window)
    window.delegate = self

    vaultPopUp.target = self
    vaultPopUp.action = #selector(vaultChanged)
    hotKeyButton.bezelStyle = .rounded
    hotKeyButton.target = self
    hotKeyButton.action = #selector(startRecording)
    choicesStack.orientation = .vertical
    choicesStack.alignment = .leading
    choicesStack.spacing = 4
    choicesStack.translatesAutoresizingMaskIntoConstraints = false
    choicesScroll.documentView = choicesStack
    choicesScroll.drawsBackground = false
    choicesScroll.hasVerticalScroller = true
    choicesScroll.autohidesScrollers = true
    addButton.title = "Add Note or Folder…"
    addButton.bezelStyle = .rounded
    addButton.target = self
    addButton.action = #selector(addFavorite)
    favoritesHint.font = .systemFont(ofSize: 11)
    favoritesHint.textColor = .secondaryLabelColor
    favoritesHint.preferredMaxLayoutWidth = 260
    let save = NSButton(title: "Save", target: self, action: #selector(save))
    save.keyEquivalent = "\r"

    let grid = NSGridView(views: [
      [NSTextField(labelWithString: "Vault"), vaultPopUp],
      [NSTextField(labelWithString: "Choices"), choicesScroll],
      [NSGridCell.emptyContentView, addButton],
      [NSGridCell.emptyContentView, favoritesHint],
      [NSTextField(labelWithString: "Variable"), variableField],
      [NSTextField(labelWithString: "Reminders list"), reminderListField],
      [NSTextField(labelWithString: "Hotkey"), hotKeyButton],
      [NSGridCell.emptyContentView, loginBox],
      [NSGridCell.emptyContentView, save],
    ])
    grid.column(at: 0).xPlacement = .trailing
    grid.rowSpacing = 12
    grid.translatesAutoresizingMaskIntoConstraints = false
    variableField.widthAnchor.constraint(equalToConstant: 200).isActive = true
    reminderListField.widthAnchor.constraint(equalToConstant: 200).isActive = true
    choicesHeight.isActive = true
    choicesScroll.widthAnchor.constraint(equalToConstant: 260).isActive = true
    choicesStack.widthAnchor.constraint(equalTo: choicesScroll.contentView.widthAnchor).isActive =
      true
    let content = window.contentView!
    content.addSubview(grid)
    NSLayoutConstraint.activate([
      grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
      grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
      grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
      grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
    ])
  }

  required init?(coder: NSCoder) { fatalError("unused") }

  func present(config: Config) {
    keyCode = config.keyCode
    modifiers = config.modifiers
    savedChoices = config.choices
    favoriteBoxes = config.favorites.map(favoriteBox)
    variableField.stringValue = config.variable
    reminderListField.stringValue = config.reminderList
    loginBox.state = SMAppService.mainApp.status == .enabled ? .on : .off
    reloadVaults(selecting: config.vault)
    updateHotKeyTitle()
    window?.center()
    NSApp.activate(ignoringOtherApps: true)
    showWindow(nil)
  }

  private func reloadVaults(selecting selected: String?) {
    var names = Vault.names()
    if let selected, !names.contains(selected) { names.append(selected) }
    vaultPopUp.removeAllItems()
    vaultPopUp.addItem(withTitle: Self.openVaultTitle)
    vaultPopUp.menu?.addItem(.separator())
    vaultPopUp.addItems(withTitles: names)
    if let selected { vaultPopUp.selectItem(withTitle: selected) }
    reloadChoices()
  }

  private var selectedVault: String? {
    vaultPopUp.indexOfSelectedItem == 0 ? nil : vaultPopUp.titleOfSelectedItem
  }

  @objc private func vaultChanged() {
    savedChoices = nil
    favoriteBoxes = []
    reloadChoices()
  }

  private func reloadChoices() {
    for view in choicesStack.arrangedSubviews { view.removeFromSuperview() }
    let data = try? Vault.resolve(name: selectedVault).choicesData()
    let shared = data.flatMap { try? Choices.shared(in: $0, variable: variableField.stringValue) }
    // The shared choice is not a destination: it is how notes and folders are written.
    let names = (data.flatMap { try? Choices.names(in: $0) } ?? []).filter { $0 != shared }
    if names.isEmpty {
      choicesStack.addArrangedSubview(NSTextField(labelWithString: "No QuickAdd choices found."))
    }
    choiceBoxes = names.map { name in
      let box = NSButton(checkboxWithTitle: name, target: nil, action: nil)
      box.state = savedChoices.map { $0.contains(name) } ?? true ? .on : .off
      return box
    }
    for box in choiceBoxes + favoriteBoxes { choicesStack.addArrangedSubview(box) }
    addButton.isEnabled = shared != nil
    // Hide the whole row: a hidden cell still takes its height.
    (favoritesHint.superview as? NSGridView)?.cell(for: favoritesHint)?.row?.isHidden =
      shared != nil
    fitChoices()
  }

  private func favoriteBox(_ path: String) -> NSButton {
    let box = NSButton(checkboxWithTitle: path, target: nil, action: nil)
    box.state = .on
    box.lineBreakMode = .byTruncatingMiddle
    box.toolTip = path
    return box
  }

  @objc private func addFavorite() {
    guard let vault = try? Vault.resolve(name: selectedVault) else { return NSSound.beep() }
    let open = NSOpenPanel()
    open.directoryURL = vault.path
    open.canChooseDirectories = true
    open.allowsMultipleSelection = true
    open.prompt = "Add"
    guard open.runModal() == .OK else { return }
    let known = favoriteBoxes.map(\.title)
    let paths = open.urls.compactMap(vault.relativePath(of:))
    // A file outside the vault cannot be a destination.
    if paths.count < open.urls.count { NSSound.beep() }
    for path in paths where !known.contains(path) {
      let box = favoriteBox(path)
      favoriteBoxes.append(box)
      choicesStack.addArrangedSubview(box)
    }
    fitChoices()
  }

  private func fitChoices() {
    // A long list scrolls, so that Save stays on the screen.
    choicesHeight.constant = min(choicesStack.fittingSize.height, 240)
  }

  @objc private func save() {
    let variable = variableField.stringValue.trimmingCharacters(in: .whitespaces)
    let list = reminderListField.stringValue.trimmingCharacters(in: .whitespaces)
    guard !variable.isEmpty, !list.isEmpty else { return NSSound.beep() }
    var config = Config.default
    config.vault = selectedVault
    config.variable = variable
    config.reminderList = list
    config.choices = Choices.setting(
      saved: savedChoices, available: choiceBoxes.map(\.title),
      checked: choiceBoxes.filter { $0.state == .on }.map(\.title))
    config.favorites = favoriteBoxes.filter { $0.state == .on }.map(\.title)
    config.keyCode = keyCode
    config.modifiers = modifiers
    do {
      try FileManager.default.createDirectory(
        at: Config.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      try config.serialized().write(to: Config.fileURL, atomically: true, encoding: .utf8)
      let enabled = SMAppService.mainApp.status == .enabled
      if (loginBox.state == .on) != enabled {
        if enabled {
          try SMAppService.mainApp.unregister()
        } else {
          try SMAppService.mainApp.register()
        }
      }
    } catch {
      return onError?(error) ?? ()
    }
    window?.close()
    onSave?()
  }

  func windowWillClose(_ notification: Notification) { stopRecording() }

  // MARK: Hotkey recorder

  @objc private func startRecording() {
    stopRecording()
    hotKeyButton.title = "Press shortcut…"
    onRecording?(true)
    recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self else { return event }
      let mask = Self.carbonModifiers(event.modifierFlags)
      if event.keyCode == UInt16(kVK_Escape) && mask == 0 {
        stopRecording()
        return nil
      }
      // A shortcut without a modifier would swallow a plain key everywhere.
      guard mask != 0 else {
        NSSound.beep()
        return nil
      }
      keyCode = UInt32(event.keyCode)
      modifiers = mask
      stopRecording()
      return nil
    }
  }

  private func stopRecording() {
    if let recorder {
      NSEvent.removeMonitor(recorder)
      self.recorder = nil
      onRecording?(false)
    }
    updateHotKeyTitle()
  }

  private func updateHotKeyTitle() {
    hotKeyButton.title = Self.describe(keyCode: keyCode, modifiers: modifiers)
  }

  static func eventModifiers(_ mask: UInt32) -> NSEvent.ModifierFlags {
    var flags: NSEvent.ModifierFlags = []
    if mask & UInt32(cmdKey) != 0 { flags.insert(.command) }
    if mask & UInt32(shiftKey) != 0 { flags.insert(.shift) }
    if mask & UInt32(optionKey) != 0 { flags.insert(.option) }
    if mask & UInt32(controlKey) != 0 { flags.insert(.control) }
    return flags
  }

  private static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
    var mask = 0
    if flags.contains(.command) { mask |= cmdKey }
    if flags.contains(.shift) { mask |= shiftKey }
    if flags.contains(.option) { mask |= optionKey }
    if flags.contains(.control) { mask |= controlKey }
    return UInt32(mask)
  }

  private static func describe(keyCode: UInt32, modifiers: UInt32) -> String {
    var text = ""
    if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
    if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
    if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
    if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
    return text + keyName(keyCode)
  }

  /// Asks the current keyboard layout for the key's character. Carbon has no name table.
  static func keyName(_ keyCode: UInt32) -> String {
    let fallback = "Key \(keyCode)"
    guard
      let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
      let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
    else { return fallback }
    let layout = unsafeBitCast(raw, to: CFData.self)
    var dead: UInt32 = 0
    var length = 0
    var chars = [UniChar](repeating: 0, count: 4)
    let status = UCKeyTranslate(
      CFDataGetBytePtr(layout).withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { $0 },
      UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
      OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &length, &chars)
    guard status == noErr, length > 0 else { return fallback }
    return String(utf16CodeUnits: chars, count: length).uppercased()
  }
}
