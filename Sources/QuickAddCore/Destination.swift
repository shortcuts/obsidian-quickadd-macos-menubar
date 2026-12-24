import Foundation

/// Where a capture goes: a QuickAdd choice, or a note or folder that the shared choice writes to.
public struct Destination: Equatable {
  /// The QuickAdd choice that runs.
  public let choice: String
  /// A path in the vault, for the shared choice only. A folder ends with `/`.
  public let path: String?

  public init(choice: String, path: String? = nil) {
    self.choice = choice
    self.path = path
  }

  /// Identifies the destination in `UserDefaults`.
  public var id: String { path ?? choice }

  public var title: String {
    guard let path else { return choice }
    let name = path.split(separator: "/").last.map(String.init) ?? path
    return name.hasSuffix(".md") ? String(name.dropLast(3)) : name
  }

  /// The note that receives the text. A folder gets a note named after the first line. QuickAdd
  /// opens a picker for a bare folder, so the path must always name a note.
  public func target(for text: String) -> String? {
    guard let path, path.hasSuffix("/") else { return path }
    return path + Self.noteName(for: text) + ".md"
  }

  /// Obsidian and macOS reject some of these characters in a file name, and the others break
  /// links to the note.
  static func noteName(for text: String) -> String {
    let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    let cleaned = line.map { #"/\:*?"<>|#^[]{}"#.contains($0) ? " " : $0 }
    let words = String(cleaned).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    let name = String(words.prefix(60))
      .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    return name.isEmpty ? "Untitled" : name
  }
}

/// What the prompt offers.
public struct Destinations: Equatable {
  public let favorites: [Destination]
  /// The choice that writes to any note, or `nil` when the vault has none. Folders need it.
  public let sharedChoice: String?

  /// The `choices` setting first, then the `favorites` setting.
  public init(data: Data, vault: String, config: Config) throws {
    let shared = try Choices.shared(in: data, variable: config.variable)
    let names = try Choices.names(in: data).filter { $0 != shared }
    let paths = shared.map { choice in
      config.favorites.map { Destination(choice: choice, path: $0) }
    }
    favorites =
      Choices.select(from: names, wanted: config.choices).map { Destination(choice: $0) }
      + (paths ?? [])
    sharedChoice = shared
    guard favorites.isEmpty, shared == nil else { return }
    if names.isEmpty { throw QuickAddError.noChoices(vault) }
    throw QuickAddError.noMatchingChoices(vault: vault, available: names)
  }
}
