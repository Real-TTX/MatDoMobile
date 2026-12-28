import Foundation
import MatKit

/// How long a text may be. MatDo cuts what is longer without a word, and MatDo Desktop and the page of MatCloud then refuse every change of such a record: so
/// nothing longer is saved here, and what was typed stays in its field. Counted as the servers count, in UTF-16 units and without the spaces around the text.
enum Limits {
    static let title = 500
    /// The whole line of a quick add; what the parser reads as the title may have `title`.
    static let quickText = 2_000
    static let description = 10_000
    static let comment = 5_000
    /// A project, a section, a team.
    static let name = 120
    static let label = 60
    static let teamDescription = 1_000

    /// How many characters a text is too long; 0 when it fits.
    static func excess(_ text: String?, _ limit: Int) -> Int {
        guard let text else { return 0 }
        return max(0, text.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count - limit)
    }

    /// The same for a field that may be changed: a text that was too long already and is not touched stops nobody.
    static func excess(_ text: String?, _ limit: Int, changedFrom before: String?) -> Int {
        (text ?? "") == (before ?? "") ? 0 : excess(text, limit)
    }

    /// The sentence under a field; nil when the text fits.
    static func hint(_ excess: Int) -> String? {
        excess > 0 ? String(localized: "Too long by \(excess) characters.") : nil
    }
}

extension String {
    /// As far as a server keeps it. A character is not cut in two.
    func cut(to length: Int) -> String {
        guard utf16.count > length else { return self }
        let end = utf16.index(utf16.startIndex, offsetBy: length)
        return String(self[..<(end.samePosition(in: unicodeScalars) ?? utf16.index(before: end))])
    }

    /// The name a server has for the one that was written: the same, or that one as far as it fits.
    func isKeptName(of written: String) -> Bool {
        isSameName(as: written) || isSameName(as: written.trimmingCharacters(in: .whitespacesAndNewlines).cut(to: Limits.name))
    }

    /// Without U+0000, which comes along in text copied from elsewhere: nobody sees it, and the database of MatDo takes no text that has it.
    var withoutNulls: String {
        unicodeScalars.contains("\0") ? String(String.UnicodeScalarView(unicodeScalars.filter { $0 != "\0" })) : self
    }
}

extension JSONValue {
    /// The same value, a text without U+0000.
    var withoutNulls: JSONValue {
        if case .string(let text) = self { return .string(text.withoutNulls) }
        return self
    }
}
