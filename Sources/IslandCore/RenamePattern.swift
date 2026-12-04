import Foundation

public enum RenamePattern {
    public static let presets = ["{date} {name}", "{name} {n:2}", "{parent} – {name}"]

    /// Replace known tokens in one pass so token-like text in a filename stays literal.
    public static func apply(_ pattern: String, name: String, isFolder: Bool, date: Date,
                             index: Int, parent: String, calendar: Calendar = .current) -> String {
        let ext = isFolder ? "" : (name as NSString).pathExtension
        let stem = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        let clock = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let tokens = [
            "name": stem, "ext": ext, "parent": parent, "n": String(index),
            "date": "\(padded(clock.year ?? 0, to: 4))-\(padded(clock.month ?? 0, to: 2))-\(padded(clock.day ?? 0, to: 2))",
            "time": "\(padded(clock.hour ?? 0, to: 2))\(padded(clock.minute ?? 0, to: 2))\(padded(clock.second ?? 0, to: 2))",
        ]
        var result = ""
        var end = pattern.startIndex
        for match in pattern.matches(of: /\{([^{}]+)\}/) {
            let token = String(match.1)
            let replacement: String?
            if token.hasPrefix("n:"), let width = Int(token.dropFirst(2)), width > 0 {
                replacement = padded(index, to: min(width, 255))
            } else {
                replacement = tokens[token]
            }
            result += pattern[end..<match.range.lowerBound]
            result += replacement ?? String(match.0)
            end = match.range.upperBound
        }
        result += pattern[end...]
        result = result.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty, result != ".", result != ".." else { return name }
        return !ext.isEmpty && !pattern.contains("{ext}")
            ? "\(result).\(ext.replacingOccurrences(of: ":", with: "-"))" : result
    }

    public static func preview(_ pattern: String, names: [String], date: Date) -> [String] {
        names.enumerated().map { apply(pattern, name: $0.element, isFolder: false, date: date,
                                       index: $0.offset + 1, parent: "") }
    }

    private static func padded(_ value: Int, to width: Int) -> String {
        let text = String(value)
        return String(repeating: "0", count: max(0, width - text.count)) + text
    }
}
