import Foundation
import MatKit

/// A file attached to a task of a MatDo server, as the feed names it; its bytes come by a call of their own (MatDo `docs/APP-API.md`). A list on this iPhone has no
/// such field: there the files themselves say what is attached (`AttachmentFiles`).
struct DoAttachment: Hashable, Sendable, Identifiable {
    var fields: [String: JSONValue]

    var id: String { fields["id"]?.text ?? "" }
    var name: String { fields["name"]?.string ?? "" }
    var size: Int64 { fields["size"]?.int ?? 0 }
    var createdAt: Date? { fields["createdAt"]?.string.flatMap(ISODate.parse) }
    var createdBy: String? { fields["createdBy"]?.string }
    var createdById: String? { fields["createdById"]?.text }

    init(fields: [String: JSONValue]) {
        self.fields = fields
    }
}

extension DoTask {
    /// Oldest first.
    var attachments: [DoAttachment] {
        get { (fields["attachments"]?.array ?? []).compactMap { $0.object.map(DoAttachment.init(fields:)) } }
        set { fields["attachments"] = .array(newValue.map { .object($0.fields) }) }
    }
}

/// The limits of attachments, the same for every kind of list: a PORT of MatDo.Domain's `AttachmentRules`, and the name as the server cleans it (`AttachmentService.CleanName`).
enum AttachmentRules {
    static let maxBytes: Int64 = 25 * 1024 * 1024
    static let maxPerTask = 50
    static let maxName = 255
    /// Programs and scripts (Windows, macOS, Linux, Java, Android): never attached.
    static let programs: Set<String> = [
        "exe", "msi", "msix", "appx", "bat", "cmd", "com", "scr", "pif", "ps1", "psm1", "vbs", "vbe", "js", "jse", "wsf", "wsh", "hta",
        "cpl", "msc", "lnk", "url", "reg", "dll", "sys", "jar", "app", "pkg", "dmg", "command", "sh", "appimage", "apk",
    ]

    /// A program or a script by its name; a dot or a space at the end does not hide it.
    static func isProgram(_ name: String) -> Bool {
        var name = name[...]
        while name.last == "." || name.last == " " { name.removeLast() }
        return programs.contains(fileExtension(String(name)).lowercased())
    }

    /// What is wrong with a file (nil: it may be attached), in the order of the domain; `attached` is how many the task has already.
    static func check(_ name: String, size: Int64, attached: Int) -> AttachmentProblem? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .noName }
        if isProgram(name) { return .program }
        if size > maxBytes { return .tooLarge }
        if attached >= maxPerTask { return .tooMany }
        return size == 0 ? .empty : nil
    }

    /// A name as a file of every system takes it: no folder, no control or reserved character, at most 255 characters with the extension kept.
    static func cleanName(_ name: String) -> String {
        let bare = name.precomposedStringWithCanonicalMapping.replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/", omittingEmptySubsequences: false).last ?? ""
        let reserved = Set("<>:\"|?*".unicodeScalars)
        var cleaned = String(String.UnicodeScalarView(bare.unicodeScalars.map { $0.properties.generalCategory == .control || reserved.contains($0) ? " " : $0 }))
        cleaned = cleaned.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: ".")).trimmingCharacters(in: .whitespaces)
        cleaned = cleaned.split(separator: " ").joined(separator: " ")
        guard cleaned.utf16.count > maxName else { return cleaned }
        let ending = shortEnding(of: cleaned)
        return cleaned.cut(to: maxName - ending.utf16.count).trimmingCharacters(in: .whitespaces) + ending
    }

    /// The name of its file on this iPhone: a file system counts bytes, and an umlaut has two. `number` is for the second one of a name: "Angebot (2).pdf".
    static func diskName(_ name: String, number: Int = 1) -> String {
        let cleaned = cleanName(name).isEmpty ? "-" : cleanName(name)
        let ending = shortEnding(of: cleaned)
        let tail = (number > 1 ? " (\(number))" : "") + ending
        var stem = String(cleaned.dropLast(ending.count))
        while stem.utf8.count + tail.utf8.count > maxName { stem.removeLast() }
        return stem + tail
    }

    /// ".pdf"; empty without an extension, or with one too long to be one.
    private static func shortEnding(of name: String) -> String {
        let ending = fileExtension(name)
        return ending.isEmpty || ending.utf16.count > 15 ? "" : "." + ending
    }

    private static func fileExtension(_ name: String) -> String {
        name.lastIndex(of: ".").map { String(name[name.index(after: $0)...]) } ?? ""
    }
}

/// Why a file is not attached.
enum AttachmentProblem: Error, Equatable, LocalizedError {
    case noName, program, tooLarge, tooMany, empty
    case folder
    case unreadable
    /// The task was deleted meanwhile.
    case noTask
    /// The attachment was removed meanwhile.
    case gone

    var errorDescription: String? {
        switch self {
        case .noName: return String(localized: "The file has no name.")
        case .program: return String(localized: "Programs and scripts cannot be attached.")
        case .tooLarge: return String(localized: "The file is too large (at most \(AttachmentText.size(AttachmentRules.maxBytes))).")
        case .tooMany: return String(localized: "A task carries at most \(AttachmentRules.maxPerTask) attachments.")
        case .empty: return String(localized: "The file is empty.")
        case .folder: return String(localized: "Folders cannot be attached.")
        case .unreadable: return String(localized: "The file could not be read.")
        case .noTask: return String(localized: "The task is gone.")
        case .gone: return String(localized: "This attachment is gone.")
        }
    }
}

enum AttachmentText {
    /// A size in words as MatDo and its desktop write it: 820 B, 184 KB, 1,3 MB, 25 MB.
    static func size(_ bytes: Int64, locale: Locale = AppLanguage.locale) -> String {
        let units = ["B", "KB", "MB", "GB"]
        var value = Double(bytes)
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }

        let isWhole = unit == 0 || value >= 10 || value.truncatingRemainder(dividingBy: 1) == 0
        return value.formatted(.number.precision(.fractionLength(isWhole ? 0 : 1)).grouping(.never).locale(locale)) + " " + units[unit]
    }
}
