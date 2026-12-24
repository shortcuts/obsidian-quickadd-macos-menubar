import Foundation

public enum Choices {
  private struct Root: Decodable {
    let choices: [Choice]
  }

  private struct Choice: Decodable {
    let name: String
    let type: String
    let choices: [Choice]?
    let captureTo: String?
  }

  /// The URI variable that carries the note path to the shared choice.
  public static let targetVariable = "target"

  /// Finds the shared choice: a Capture whose target is exactly `{{VALUE:target}}`, so it
  /// writes to any note the app names.
  public static func shared(in data: Data, variable: String) throws -> String? {
    guard variable != targetVariable else { return nil }
    func find(_ choices: [Choice]) -> String? {
      for choice in choices {
        if choice.type == "Multi", let name = find(choice.choices ?? []) { return name }
        let target = choice.captureTo?.filter { !$0.isWhitespace }.lowercased()
        if choice.type == "Capture", target == "{{value:\(targetVariable)}}" { return choice.name }
      }
      return nil
    }
    return find(try JSONDecoder().decode(Root.self, from: data).choices)
  }

  /// Lists the names QuickAdd accepts in `choice=`. A `Multi` choice is a folder, so its
  /// children count and the folder itself does not.
  public static func names(in data: Data) throws -> [String] {
    func flatten(_ choices: [Choice]) -> [String] {
      choices.flatMap { $0.type == "Multi" ? flatten($0.choices ?? []) : [$0.name] }
    }
    return flatten(try JSONDecoder().decode(Root.self, from: data).choices)
  }

  /// Applies the `choices` setting. Wanted names that the vault lacks drop out, so a renamed
  /// choice does not break the others.
  public static func select(from available: [String], wanted: [String]?) -> [String] {
    guard let wanted else { return available }
    return wanted.filter(available.contains)
  }

  /// The `choices` setting after the user checks names in Settings. It keeps the saved order,
  /// and it keeps the whole setting when the vault's choices could not be read.
  public static func setting(
    saved: [String]?, available: [String], checked: [String]
  ) -> [String]? {
    guard !available.isEmpty else { return saved }
    let saved = saved ?? []
    let ordered = saved.filter(checked.contains) + checked.filter { !saved.contains($0) }
    // Every box checked means "all", so choices added to the vault later appear on their own.
    // A saved list that already names them all is an order the user chose.
    if checked.count == available.count, !available.allSatisfy(saved.contains) { return nil }
    return ordered
  }

  public struct Problem: Equatable {
    public let name: String
    public let message: String
  }

  /// Flags choices whose placeholders QuickAdd cannot fill from the URI: `{{MVALUE}}`,
  /// `{{VDATE}}`, `{{FIELD}}` or a `{{VALUE:<other>}}`. QuickAdd prompts for those inside
  /// Obsidian, which defeats the app. Text in files that a choice links to is not scanned.
  public static func problems(in data: Data, variable: String) throws -> [Problem] {
    let shared = try shared(in: data, variable: variable)
    let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    var found: [Problem] = []

    func strings(in value: Any) -> [String] {
      switch value {
      case let text as String: return [text]
      case let list as [Any]: return list.flatMap(strings)
      // QuickAdd ignores a group whose toggle is off.
      case let object as [String: Any]:
        return object["enabled"] as? Bool == false ? [] : object.values.flatMap(strings)
      default: return []
      }
    }

    func visit(_ choices: [Any]) {
      for case let choice as [String: Any] in choices {
        if choice["type"] as? String == "Multi" {
          visit(choice["choices"] as? [Any] ?? [])
          continue
        }
        let isShared = shared != nil && choice["name"] as? String == shared
        let filled = isShared ? [variable, targetVariable] : [variable]
        var bad: [String] = []
        for text in strings(in: choice.filter { $0.key != "choices" }) {
          for token in placeholders(in: text, filled: filled) where !bad.contains(token) {
            bad.append(token)
          }
        }
        guard !bad.isEmpty, let name = choice["name"] as? String else { continue }
        found.append(
          Problem(
            name: name,
            message:
              "Obsidian will ask for input because of \(bad.joined(separator: ", ")). "
              + "Replace it with {{VALUE:\(variable)}} in this choice."))
      }
    }
    visit(root?["choices"] as? [Any] ?? [])
    return found
  }

  private static func placeholders(in text: String, filled: [String]) -> [String] {
    let pattern = #"\{\{\s*(VALUE|NAME|MVALUE|VDATE|FIELD)\s*(?::([^}|]*))?[^}]*\}\}"#
    let regex = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    let whole = NSRange(text.startIndex..., in: text)
    return regex.matches(in: text, range: whole).compactMap { match in
      let kind = (text as NSString).substring(with: match.range(at: 1)).uppercased()
      let argument = Range(match.range(at: 2), in: text).map {
        text[$0].trimmingCharacters(in: .whitespaces)
      }
      switch (kind, argument) {
      case ("VALUE", let name?) where filled.contains(name): return nil
      case ("VALUE", nil), ("NAME", _), ("MVALUE", _?): return nil
      default: return (text as NSString).substring(with: match.range)
      }
    }
  }
}
