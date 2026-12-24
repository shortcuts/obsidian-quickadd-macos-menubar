import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.mainMenu = makeMainMenu()
// No Dock icon: the app lives in the menu bar.
app.setActivationPolicy(.accessory)
app.run()
