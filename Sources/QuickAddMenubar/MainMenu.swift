import AppKit

/// The menu never shows, because the app has no Dock icon. AppKit still routes the standard
/// editing shortcuts through it, and without it they do nothing.
func makeMainMenu() -> NSMenu {
  let edit = NSMenu(title: "Edit")
  edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
  edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
  edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
  edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
  edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
  edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
  let window = NSMenu(title: "Window")
  window.addItem(
    withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

  let main = NSMenu()
  // AppKit treats the first submenu as the application menu.
  for menu in [NSMenu(), edit, window] {
    let item = NSMenuItem()
    item.submenu = menu
    main.addItem(item)
  }
  return main
}
