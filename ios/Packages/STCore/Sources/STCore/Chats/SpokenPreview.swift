import Foundation

/// The last message as a chat list shows it.
public enum SpokenPreview {
    /// What is said, without the `*actions*`; the actions when nothing is said.
    public static func text(from message: String) -> String {
        let flat = message.split(whereSeparator: \.isWhitespace).joined(separator: " ").replacingOccurrences(of: "**", with: "")
        var spoken = ""
        var isAction = false
        for character in flat {
            if character == "*" {
                isAction.toggle()
                spoken.append(" ")
            } else if !isAction {
                spoken.append(character)
            }
        }
        // An odd asterisk is not an action: "2 * 3".
        let result = isAction ? "" : tidy(spoken)
        return result.isEmpty ? tidy(flat.replacingOccurrences(of: "*", with: "")) : result
    }

    private static func tidy(_ text: String) -> String {
        text.filter { $0 != "`" }.split(separator: " ").joined(separator: " ")
    }
}
