import AppKit
import Carbon.HIToolbox
import Foundation
import Testing

@testable import QuickAddCore

@Suite struct QuickAddURLTests {
  @Test func encodesReservedCharacters() {
    let url = quickAddURL(
      vault: "my notes", choice: "Add Todo", variable: "text", value: "a&b+c=d 100%")
    #expect(
      url.absoluteString
        == "obsidian://quickadd?vault=my%20notes&choice=Add%20Todo&value-text=a%26b%2Bc%3Dd%20100%25&value-value=a%26b%2Bc%3Dd%20100%25"
    )
  }

  @Test func encodesNonAscii() {
    let url = quickAddURL(vault: "v", choice: "c", variable: "text", value: "café ☕")
    #expect(url.absoluteString.contains("value-text=caf%C3%A9%20%E2%98%95&"))
  }

  @Test func keepsNewlinesOutOfTheQuery() {
    let url = quickAddURL(vault: "v", choice: "c", variable: "text", value: "a\nb")
    #expect(url.absoluteString.contains("value-text=a%0Ab&"))
  }

  @Test func encodesTheTargetNote() {
    let url = quickAddURL(
      vault: "v", choice: "c", variable: "value", value: "a", target: "10 R&D/Café.md")
    #expect(url.absoluteString.hasSuffix("&value-target=10%20R%26D%2FCaf%C3%A9.md"))
  }

  @Test func sendsAVariableNamedValueOnce() {
    let url = quickAddURL(vault: "v", choice: "c", variable: "value", value: "a")
    #expect(url.absoluteString == "obsidian://quickadd?vault=v&choice=c&value-value=a")
  }
}

@Suite struct PasteTests {
  @Test func oneFile() {
    #expect(pastePaths([URL(fileURLWithPath: "/tmp/a.png")]) == "/tmp/a.png")
  }

  @Test func twoFilesJoinWithASpace() {
    let urls = [URL(fileURLWithPath: "/tmp/a.png"), URL(fileURLWithPath: "/tmp/b.pdf")]
    #expect(pastePaths(urls) == "/tmp/a.png /tmp/b.pdf")
  }

  @Test func keepsSpacesInAPath() {
    #expect(pastePaths([URL(fileURLWithPath: "/tmp/my file.png")]) == "/tmp/my file.png")
  }

  @Test func keepsNonAscii() {
    #expect(pastePaths([URL(fileURLWithPath: "/tmp/café ☕.png")]) == "/tmp/café ☕.png")
  }

  @Test func ignoresWebURLs() {
    let urls = [URL(string: "https://example.com/a.png")!, URL(fileURLWithPath: "/tmp/a.png")]
    #expect(pastePaths(urls) == "/tmp/a.png")
  }

  @Test func emptyList() {
    #expect(pastePaths([]) == "")
  }

  @Test func commandAloneIsPaste() {
    #expect(isCommandOnly([.command]))
  }

  @Test func capsLockDoesNotBlockPaste() {
    #expect(isCommandOnly([.command, .capsLock]))
  }

  @Test func otherModifiersBlockPaste() {
    #expect(!isCommandOnly([.command, .shift]))
    #expect(!isCommandOnly([.command, .option]))
    #expect(!isCommandOnly([.control]))
    #expect(!isCommandOnly([]))
  }
}

@Suite struct CaptureFieldHeightTests {
  @Test func belowOneLineGrowsToOneLine() {
    #expect(captureFieldHeight(content: 0, screen: 1000) == 26)
  }

  @Test func betweenOneLineAndCapKeepsContent() {
    #expect(captureFieldHeight(content: 120, screen: 1000) == 120)
  }

  @Test func aboveCapStopsAtAFifthOfTheScreen() {
    #expect(captureFieldHeight(content: 900, screen: 1000) == 200)
  }

  @Test func zeroScreenKeepsOneLine() {
    #expect(captureFieldHeight(content: 120, screen: 0) == 26)
  }
}

@Suite struct ContrastTests {
  @Test func keepsWhiteOnDarkColorsOnly() {
    #expect(readableTextColor(on: NSColor(srgbRed: 0, green: 0.39, blue: 0.88, alpha: 1)) == .white)
    #expect(readableTextColor(on: NSColor(srgbRed: 1, green: 0.8, blue: 0, alpha: 1)) == .black)
  }
}

@Suite struct ChoicesTests {
  @Test func listsTopLevelChoices() throws {
    let data = Data(
      #"{"choices":[{"name":"TODO","type":"Capture"},{"name":"Daily","type":"Capture"}]}"#.utf8)
    #expect(try Choices.names(in: data) == ["TODO", "Daily"])
  }

  @Test func flattensMultiChoices() throws {
    let data = Data(
      #"""
      {"choices":[
        {"name":"Folder","type":"Multi","choices":[{"name":"Inner","type":"Template"}]},
        {"name":"Top","type":"Macro"}
      ]}
      """#.utf8)
    #expect(try Choices.names(in: data) == ["Inner", "Top"])
  }

  @Test func ignoresUnknownKeys() throws {
    let data = Data(
      #"{"version":"2","choices":[{"id":"x","name":"A","type":"Capture","format":{}}]}"#.utf8)
    #expect(try Choices.names(in: data) == ["A"])
  }
}

@Suite struct ProblemsTests {
  private func problems(_ json: String, variable: String = "text") throws -> [String: String] {
    Dictionary(
      uniqueKeysWithValues: try Choices.problems(in: Data(json.utf8), variable: variable)
        .map { ($0.name, $0.message) })
  }

  @Test func acceptsBareValueAndName() throws {
    let found = try problems(
      #"""
      {"choices":[
        {"name":"A","type":"Capture","format":{"format":"- {{VALUE}} {{value|trim}}"}},
        {"name":"B","type":"Template","fileName":"{{NAME}}"}
      ]}
      """#)
    #expect(found.isEmpty)
  }

  @Test func flagsOtherNamesAndMathValue() throws {
    let found = try problems(
      #"""
      {"choices":[
        {"name":"A","type":"Capture","format":"{{VALUE:title}}"},
        {"name":"B","type":"Capture","format":"{{MVALUE}}"}
      ]}
      """#)
    #expect(Set(found.keys) == ["A", "B"])
  }

  @Test func acceptsTheConfiguredVariable() throws {
    let found = try problems(
      #"""
      {"choices":[
        {"name":"A","type":"Capture","format":"{{VALUE:text}}"},
        {"name":"B","type":"Capture","format":"{{value: text | trim}}"},
        {"name":"C","type":"Capture","format":"{{DATE:YYYY}} {{VALUE:text|case:lower}}"}
      ]}
      """#)
    #expect(found.isEmpty)
  }

  @Test func usesTheConfiguredVariableInTheAdvice() throws {
    let found = try problems(
      #"{"choices":[{"name":"A","type":"Capture","format":"{{MVALUE}}"}]}"#, variable: "note")
    #expect(found["A"]?.contains("{{VALUE:note}}") == true)
  }

  @Test func flagsDateAndFieldPrompts() throws {
    let found = try problems(
      #"""
      {"choices":[
        {"name":"A","type":"Capture","format":"{{VDATE:due,YYYY-MM-DD}} {{VALUE:text}}"},
        {"name":"B","type":"Capture","format":"{{FIELD:status}} {{VALUE:text}}"}
      ]}
      """#)
    #expect(Set(found.keys) == ["A", "B"])
  }

  @Test func skipsDisabledFormats() throws {
    let found = try problems(
      #"""
      {"choices":[{"name":"A","type":"Template",
        "fileNameFormat":{"enabled":false,"format":"{{VALUE:old}}"}}]}
      """#)
    #expect(found.isEmpty)
  }

  @Test func looksInsideMultiChoicesAndKeepsFolderOut() throws {
    let found = try problems(
      #"""
      {"choices":[{"name":"Folder","type":"Multi","choices":[
        {"name":"Inner","type":"Capture","format":"{{MVALUE}}"},
        {"name":"Fine","type":"Capture","format":"{{VALUE:text}}"}
      ]}]}
      """#)
    #expect(Set(found.keys) == ["Inner"])
  }
}

@Suite struct VaultTests {
  private let registry = Data(
    #"""
    {"vaults":{
      "a":{"path":"/Users/me/work"},
      "b":{"path":"/Users/me/notes","open":true}
    }}
    """#.utf8)

  @Test func prefersTheOpenVault() throws {
    #expect(try Vault.resolve(name: nil, registry: registry).name == "notes")
  }

  @Test func matchesByFolderName() throws {
    #expect(try Vault.resolve(name: "work", registry: registry).name == "work")
  }

  @Test func throwsOnUnknownName() {
    #expect(throws: QuickAddError.vaultNotFound("nope")) {
      try Vault.resolve(name: "nope", registry: registry)
    }
  }

  @Test func missingPluginDataNamesTheVault() {
    let vault = Vault(path: URL(fileURLWithPath: "/nonexistent/notes"))
    #expect(throws: QuickAddError.noChoices("notes")) { try vault.choicesData() }
  }

  @Test func locatesTheQuickAddData() throws {
    let vault = try Vault.resolve(name: "notes", registry: registry)
    #expect(vault.choicesURL.path == "/Users/me/notes/.obsidian/plugins/quickadd/data.json")
  }
}

@Suite struct SelectTests {
  @Test func keepsEverythingWithoutASetting() {
    #expect(Choices.select(from: ["A", "B"], wanted: nil) == ["A", "B"])
  }

  @Test func followsTheWantedOrder() {
    #expect(Choices.select(from: ["A", "B", "C"], wanted: ["C", "A"]) == ["C", "A"])
  }

  @Test func dropsNamesTheVaultLacks() {
    #expect(Choices.select(from: ["A"], wanted: ["Gone", "A"]) == ["A"])
  }
}

@Suite struct DestinationTests {
  private let data = Data(
    #"""
    {"choices":[
      {"name":"TODO","type":"Capture","captureTo":"TODO.md"},
      {"name":"More","type":"Multi","choices":[
        {"name":"Anywhere","type":"Capture","captureTo":"{{VALUE:target}}",
         "format":{"enabled":true,"format":"{{VALUE}}"}}
      ]}
    ]}
    """#.utf8)

  @Test func listsChoicesThenFavoritesAndHidesTheSharedChoice() throws {
    var config = Config.default
    config.favorites = ["Inbox/Ideas.md", "10 Projects/"]
    let found = try Destinations(data: data, vault: "v", config: config)
    #expect(found.favorites.map(\.title) == ["TODO", "Ideas", "10 Projects"])
    #expect(found.favorites.map(\.choice) == ["TODO", "Anywhere", "Anywhere"])
    #expect(found.sharedChoice == "Anywhere")
  }

  @Test func favoritesNeedTheSharedChoice() throws {
    var config = Config.default
    config.favorites = ["Ideas.md"]
    let plain = Data(#"{"choices":[{"name":"TODO","type":"Capture"}]}"#.utf8)
    let found = try Destinations(data: plain, vault: "v", config: config)
    #expect(found.favorites == [Destination(choice: "TODO")])
    #expect(found.sharedChoice == nil)
  }

  @Test func reportsAnEmptyList() {
    var config = Config.default
    config.choices = ["Gone"]
    let plain = Data(#"{"choices":[{"name":"TODO","type":"Capture"}]}"#.utf8)
    #expect(throws: QuickAddError.noMatchingChoices(vault: "v", available: ["TODO"])) {
      try Destinations(data: plain, vault: "v", config: config)
    }
    #expect(throws: QuickAddError.noChoices("v")) {
      try Destinations(data: Data(#"{"choices":[]}"#.utf8), vault: "v", config: .default)
    }
  }

  @Test func sharedChoiceIsNotAProblem() throws {
    #expect(try Choices.problems(in: data, variable: "text").isEmpty)
  }

  @Test(arguments: [
    ("Call Sam\nabout: x", "P/Call Sam.md"),
    ("a/b: [[c]] #d", "P/a b c d.md"),
    ("..hidden", "P/hidden.md"),
    ("???", "P/Untitled.md"),
    (String(repeating: "a", count: 70), "P/" + String(repeating: "a", count: 60) + ".md"),
  ])
  func namesANoteInAFolder(_ text: String, _ target: String) {
    #expect(Destination(choice: "c", path: "P/").target(for: text) == target)
  }

  @Test func keepsANotePath() {
    #expect(Destination(choice: "c", path: "P/Ideas.md").target(for: "x") == "P/Ideas.md")
    #expect(Destination(choice: "c").target(for: "x") == nil)
  }

  @Test func findsFoldersAndPathsInTheVault() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    for name in [".obsidian/plugins", "10 Work", "2 Café/Sub"] {
      try FileManager.default.createDirectory(
        at: root.appendingPathComponent(name), withIntermediateDirectories: true)
    }
    try Data().write(to: root.appendingPathComponent("note.md"))
    let vault = Vault(path: root)
    #expect(vault.folders() == ["2 Café/", "2 Café/Sub/", "10 Work/"])
    #expect(vault.relativePath(of: root.appendingPathComponent("2 Café/Sub")) == "2 Café/Sub/")
    #expect(vault.relativePath(of: root.appendingPathComponent("note.md")) == "note.md")
    #expect(vault.relativePath(of: root) == nil)
    #expect(vault.relativePath(of: URL(fileURLWithPath: "/tmp/other.md")) == nil)
  }
}

@Suite struct SavedChoicesTests {
  @Test(
    arguments: [
      // saved, available, checked, expected
      (["Daily", "TODO"], ["TODO", "Daily"], ["TODO", "Daily"], ["Daily", "TODO"]),
      (["Daily"], [], [], ["Daily"]),
      (["C", "A"], ["A", "B", "C"], ["A", "B"], ["A", "B"]),
      (["B"], ["A", "B"], ["A", "B"], nil),
      (nil, ["A", "B"], ["A", "B"], nil),
      (nil, ["A", "B"], ["B"], ["B"]),
      (nil, ["A"], [], []),
    ] as [([String]?, [String], [String], [String]?)])
  func keepsTheSavedOrder(
    _ row: (saved: [String]?, available: [String], checked: [String], expected: [String]?)
  ) {
    #expect(
      Choices.setting(saved: row.saved, available: row.available, checked: row.checked)
        == row.expected)
  }
}

@Suite struct TOMLTests {
  @Test func parsesStringsIntegersAndArrays() throws {
    let table = try TOML.parse(
      """
      a = "x"
      b = 41
      c = ["p", 'q']
      """)
    #expect(table == ["a": .string("x"), "b": .int(41), "c": .strings(["p", "q"])])
  }

  @Test func ignoresCommentsAndBlankLines() throws {
    let table = try TOML.parse(
      """
      # heading

      a = "x" # trailing
      """)
    #expect(table == ["a": .string("x")])
  }

  @Test func readsWindowsLineEndings() throws {
    #expect(try TOML.parse("a = \"x\"\r\nb = 41\r\n") == ["a": .string("x"), "b": .int(41)])
  }

  @Test func keepsHashInsideStrings() throws {
    #expect(try TOML.parse(#"a = "x # y""#) == ["a": .string("x # y")])
  }

  @Test func readsEscapes() throws {
    #expect(try TOML.parse(#"a = "q\"uote\\""#) == ["a": .string("q\"uote\\")])
  }

  @Test func allowsTrailingCommaAndEmptyArray() throws {
    #expect(try TOML.parse(#"a = ["x",]"#) == ["a": .strings(["x"])])
    #expect(try TOML.parse("a = []") == ["a": .strings([])])
  }

  @Test(arguments: [
    "[table]", "a", "a = ", "a = tru", #"a = "open"#, #"a = ["x" "y"]"#, "a = [\"x\"",
    #"a = "x" junk"#, "a = 1\na = 2", "= 1",
  ])
  func rejectsMalformedInput(_ text: String) {
    #expect(throws: QuickAddError.self) { try TOML.parse(text) }
  }
}

@Suite struct ConfigTests {
  @Test func emptyFileGivesDefaults() throws {
    #expect(try Config.parse("") == .default)
  }

  @Test func overridesEachKey() throws {
    let config = try Config.parse(
      """
      vault = "v"
      variable = "x"
      choices = ["B", "A"]
      reminder_list = "Inbox"
      key_code = 0
      modifiers = ["ctrl", "Option"]
      """)
    #expect(config.vault == "v")
    #expect(config.variable == "x")
    #expect(config.choices == ["B", "A"])
    #expect(config.reminderList == "Inbox")
    #expect(config.keyCode == 0)
    #expect(config.modifiers == UInt32(controlKey | optionKey))
  }

  @Test(arguments: [
    #"modifiers = ["hyper"]"#, "modifiers = []", #"variable = """#, "key_code = -1",
    #"key_code = "41""#, #"vault = 3"#, #"choices = "TODO""#, #"typo = "x""#,
    #"reminder_list = """#, "reminder_list = 3", "key_code = 128", #"favorites = "a.md""#,
    "key_code = 70000",
  ])
  func rejectsInvalidSettings(_ text: String) {
    #expect(throws: QuickAddError.self) { try Config.parse(text) }
  }

  @Test func reportsTheLineOfASyntaxError() {
    #expect(throws: QuickAddError.invalidConfig("line 2: expected `key = value`")) {
      try Config.parse("variable = \"x\"\noops")
    }
  }

  @Test(arguments: [
    Config.default,
    Config(
      vault: "My \"Vault\" \\ #1", variable: "x", choices: ["B", "A#"],
      favorites: ["Ideas.md", "10 Projects/"], reminderList: "L \"1\"",
      keyCode: 0,
      modifiers: UInt32(controlKey | optionKey | cmdKey | shiftKey)),
    Config(
      vault: nil, variable: "text", choices: [], reminderList: "QuickAdd", keyCode: 12,
      modifiers: UInt32(cmdKey)),
  ])
  func serializedConfigParsesBack(_ config: Config) throws {
    #expect(try Config.parse(config.serialized()) == config)
  }
}

@Suite struct VaultNamesTests {
  @Test func listsVaultFolderNamesSorted() {
    let json = #"{"vaults":{"a":{"path":"/x/Zeta"},"b":{"path":"/y/Alpha","open":true}}}"#
    #expect(Vault.names(registry: Data(json.utf8)) == ["Alpha", "Zeta"])
  }

  @Test func badRegistryGivesNoNames() {
    #expect(Vault.names(registry: Data("nope".utf8)).isEmpty)
  }
}

@Suite struct ReminderTests {
  @Test func keepsShortTitles() {
    #expect(Reminder.title(for: "  buy milk ") == "buy milk")
  }

  @Test func usesTheFirstLine() {
    #expect(Reminder.title(for: "first\nsecond") == "first")
  }

  @Test func cutsLongTitles() {
    let title = Reminder.title(for: String(repeating: "a", count: 100))
    #expect(title == String(repeating: "a", count: 60) + "…")
  }

  @Test func keepsATitleOfExactlyTheLimit() {
    let text = String(repeating: "é", count: 60)
    #expect(Reminder.title(for: text) == text)
  }

  @Test func encodesTheVaultName() {
    #expect(
      Reminder.vaultURL(vault: "my & notes").absoluteString
        == "obsidian://open?vault=my%20%26%20notes")
  }
}
