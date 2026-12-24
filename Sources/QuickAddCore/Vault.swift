import Foundation

public struct Vault: Equatable {
  public let name: String
  public let path: URL

  public init(path: URL) {
    self.path = path
    self.name = path.lastPathComponent
  }

  /// The QuickAdd plugin stores its choices here.
  public var choicesURL: URL {
    path.appendingPathComponent(".obsidian/plugins/quickadd/data.json")
  }

  public func choicesData() throws -> Data {
    guard FileManager.default.fileExists(atPath: choicesURL.path) else {
      throw QuickAddError.noChoices(name)
    }
    return try Data(contentsOf: choicesURL)
  }

  /// Every folder, as a path in the vault that ends with `/`. Hidden folders stay out.
  public func folders() -> [String] {
    let found = FileManager.default.enumerator(
      at: path, includingPropertiesForKeys: [.isDirectoryKey],
      options: [.skipsHiddenFiles, .skipsPackageDescendants, .producesRelativePathURLs])
    let names = (found?.allObjects as? [URL] ?? []).compactMap { url -> String? in
      guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
        return nil
      }
      let name = url.relativePath
      return name.hasSuffix("/") ? name : name + "/"
    }
    return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  }

  /// The path in the vault, with a final `/` for a folder. `nil` outside the vault, for the
  /// vault itself, and for a file that is not a note.
  public func relativePath(of url: URL) -> String? {
    let root = path.resolvingSymlinksInPath().path + "/"
    let full = url.resolvingSymlinksInPath().path
    guard full.hasPrefix(root) else { return nil }
    let isFolder =
      (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    guard isFolder || url.pathExtension.lowercased() == "md" else { return nil }
    return String(full.dropFirst(root.count)) + (isFolder ? "/" : "")
  }

  public static var registryURL: URL {
    URL(fileURLWithPath: NSHomeDirectory())
      .appendingPathComponent("Library/Application Support/obsidian/obsidian.json")
  }

  private struct Registry: Decodable {
    struct Entry: Decodable {
      let path: String
      let open: Bool?
    }
    let vaults: [String: Entry]
  }

  /// Reads Obsidian's own vault list (`obsidian.json`). Without a name, the open vault
  /// wins, so the hotkey follows the vault the user is working in.
  public static func resolve(name: String?, registry data: Data) throws -> Vault {
    guard let registry = try? JSONDecoder().decode(Registry.self, from: data) else {
      throw QuickAddError.vaultNotFound(name)
    }
    // Dictionary order is random. Sort so the choice is stable between runs.
    let entries = registry.vaults.values.sorted { $0.path < $1.path }
    let match: Registry.Entry?
    if let name {
      match = entries.first { URL(fileURLWithPath: $0.path).lastPathComponent == name }
    } else {
      match = entries.first { $0.open == true } ?? entries.first
    }
    guard let match else { throw QuickAddError.vaultNotFound(name) }
    return Vault(path: URL(fileURLWithPath: match.path))
  }

  /// Folder names of the vaults that Obsidian knows, for the Settings window.
  public static func names(registry data: Data) -> [String] {
    guard let registry = try? JSONDecoder().decode(Registry.self, from: data) else { return [] }
    return registry.vaults.values.map { URL(fileURLWithPath: $0.path).lastPathComponent }.sorted()
  }

  public static func names() -> [String] {
    (try? Data(contentsOf: registryURL)).map { names(registry: $0) } ?? []
  }

  public static func resolve(name: String?) throws -> Vault {
    guard let data = try? Data(contentsOf: registryURL) else {
      throw QuickAddError.vaultNotFound(name)
    }
    return try resolve(name: name, registry: data)
  }
}
