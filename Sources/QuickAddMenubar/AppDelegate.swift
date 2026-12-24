import AppKit
import QuickAddCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private let panel = CapturePanel()
  private let settings = SettingsWindow()
  private let captureItem = NSMenuItem(
    title: "Capture…", action: #selector(capture), keyEquivalent: "")
  private var statusItem: NSStatusItem?
  private var hotKey: HotKey?
  private var config = Config.default
  private var vault: Vault?
  private var warningItems: [NSMenuItem] = []

  func applicationDidFinishLaunching(_ notification: Notification) {
    panel.onSubmit = { [weak self] destination, text, remind in
      self?.submit(destination, text: text, remind: remind)
    }
    panel.folders = { [weak self] in self?.vault?.folders() ?? [] }
    settings.onSave = { [weak self] in self?.reloadConfig() }
    settings.onError = { [weak self] in self?.alert($0) }
    settings.onRecording = { [weak self] recording in
      if recording { self?.hotKey = nil } else { self?.reloadConfig() }
    }
    setUpStatusItem()
    reloadConfig()
  }

  private func setUpStatusItem() {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.image = NSImage(
      systemSymbolName: "square.and.pencil", accessibilityDescription: "QuickAdd")

    let menu = NSMenu()
    menu.delegate = self
    captureItem.target = self
    menu.addItem(captureItem)
    menu.addItem(.separator())
    menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
      .target = self
    menu.addItem(withTitle: "Reload Config", action: #selector(reloadConfig), keyEquivalent: "")
      .target = self
    menu.addItem(.separator())
    menu.addItem(
      withTitle: "Quit QuickAdd Menubar", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    item.menu = menu
    statusItem = item
  }

  func menuWillOpen(_ menu: NSMenu) {
    for item in warningItems { menu.removeItem(item) }
    warningItems = []
    let found = currentProblems()
    guard !found.isEmpty else { return }
    let header = NSMenuItem(
      title: "⚠ These choices ask for input in Obsidian:", action: nil, keyEquivalent: "")
    let rows = found.map { problem -> NSMenuItem in
      let row = NSMenuItem(
        title: "    \(problem.name)", action: #selector(showProblem(_:)), keyEquivalent: "")
      row.target = self
      row.representedObject = problem
      return row
    }
    warningItems = [header] + rows
    for (offset, item) in warningItems.enumerated() { menu.insertItem(item, at: 1 + offset) }
  }

  @objc private func showProblem(_ sender: NSMenuItem) {
    guard let problem = sender.representedObject as? Choices.Problem else { return }
    alert(problem.name, problem.message)
  }

  /// Problems for the choices the panel would show. Errors stay silent here: opening the
  /// panel reports them.
  private func currentProblems() -> [Choices.Problem] {
    guard let vault = try? Vault.resolve(name: config.vault),
      let data = try? vault.choicesData(),
      let names = try? Choices.names(in: data),
      let found = try? Choices.problems(in: data, variable: config.variable)
    else { return [] }
    // Without a `choices` setting every choice shows, and so does the shared choice.
    let shown = Choices.select(from: names, wanted: config.choices)
    let shared = try? Choices.shared(in: data, variable: config.variable)
    return found.filter { shown.contains($0.name) || $0.name == shared }
  }

  @objc private func reloadConfig() {
    // Parse before dropping the old hotkey, so a typo in the file does not leave the user
    // with no hotkey at all.
    let loaded: Config
    do {
      loaded = try Config.load()
    } catch {
      return alert(error)
    }
    config = loaded
    hotKey = nil
    hotKey = HotKey(keyCode: config.keyCode, modifiers: config.modifiers) { [weak self] in
      self?.capture()
    }
    // The menu shows the shortcut in its native right-aligned column.
    captureItem.keyEquivalent = SettingsWindow.keyName(config.keyCode).lowercased()
    captureItem.keyEquivalentModifierMask = SettingsWindow.eventModifiers(config.modifiers)
    if hotKey == nil {
      alert(
        "Hotkey unavailable",
        "Another app uses this key combination. Choose another shortcut in Settings….")
    }
  }

  @objc private func capture() {
    // The hotkey also closes the prompt. The draft stays for the next time.
    if panel.isVisible { return panel.orderOut(nil) }
    do {
      let vault = try Vault.resolve(name: config.vault)
      let destinations = try Destinations(
        data: vault.choicesData(), vault: vault.name, config: config)
      self.vault = vault
      let problems = Dictionary(
        currentProblems().map { ($0.name, $0.message) }, uniquingKeysWith: { first, _ in first })
      panel.show(
        destinations, problems: problems, last: UserDefaults.standard.string(forKey: "lastChoice"))
    } catch {
      alert(error)
    }
  }

  private func submit(_ destination: Destination, text: String, remind: Date?) {
    guard let vault else { return }
    UserDefaults.standard.set(destination.id, forKey: "lastChoice")
    let url = quickAddURL(
      vault: vault.name, choice: destination.choice, variable: config.variable, value: text,
      target: destination.target(for: text))
    // Do not activate: Obsidian runs the choice in the background.
    let options = NSWorkspace.OpenConfiguration()
    options.activates = false
    NSWorkspace.shared.open(url, configuration: options) { _, error in
      guard let error else { return }
      DispatchQueue.main.async {
        self.panel.restore(text)
        self.alert(error)
      }
    }
    // The capture is already on its way, so a reminder failure only warns.
    if let remind {
      Reminders.add(
        title: Reminder.title(for: text), url: Reminder.vaultURL(vault: vault.name),
        due: remind, list: config.reminderList
      ) { error in
        if let error {
          DispatchQueue.main.async {
            self.alert("Reminder not created", error.localizedDescription)
          }
        }
      }
    }
  }

  @objc private func showSettings() {
    // A broken file would otherwise be overwritten without the user seeing the error.
    do { settings.present(config: try Config.load()) } catch { alert(error) }
  }

  private func alert(_ error: Error) {
    alert("QuickAdd Menubar", error.localizedDescription)
  }

  private func alert(_ title: String, _ message: String) {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.runModal()
  }
}
