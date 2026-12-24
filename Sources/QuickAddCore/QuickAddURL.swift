import Foundation

/// Builds `obsidian://quickadd?...`. `value-<variable>` fills `{{VALUE:<variable>}}` and
/// `value-value` fills a plain `{{VALUE}}`, so the choice runs without a prompt. QuickAdd's URI
/// page says the second one cannot work, but its formatter reads it (checked with 2.33.1).
/// `target` names the note for the shared choice.
public func quickAddURL(
  vault: String, choice: String, variable: String, value: String, target: String? = nil
) -> URL {
  // URLComponents leaves `&` and `+` raw in query values, which would split the text.
  var allowed = CharacterSet.alphanumerics
  allowed.insert(charactersIn: "-._~")
  func encode(_ s: String) -> String {
    s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
  }

  var components = URLComponents()
  components.scheme = "obsidian"
  components.host = "quickadd"
  var query =
    "vault=\(encode(vault))&choice=\(encode(choice))&value-\(encode(variable))=\(encode(value))"
  if variable != "value" { query += "&value-value=\(encode(value))" }
  if let target { query += "&value-\(Choices.targetVariable)=\(encode(target))" }
  components.percentEncodedQuery = query
  return components.url!
}
