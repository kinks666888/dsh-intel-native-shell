import Foundation

public enum HarnessHostURLParser {
    public static func localURL(in text: String) -> URL? {
        let pattern = #"https?://127\.0\.0\.1:[0-9]{1,5}[^\s\"'<>]*"#
        guard let range = text.range(of: pattern, options: .regularExpression),
              let url = URL(string: String(text[range])),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host == "127.0.0.1",
              url.user == nil,
              url.password == nil,
              url.port.map({ (1...65_535).contains($0) }) == true else { return nil }
        return url
    }
}
