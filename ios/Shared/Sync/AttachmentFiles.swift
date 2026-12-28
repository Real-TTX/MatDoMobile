import Foundation
import MatKit

/// A file on its way to a MatDo server: it lies on this iPhone until MatDo has it (`AttachmentFiles.waiting`), so it can be attached without a network as well.
struct WaitingFile: Codable, Equatable, Identifiable, Sendable {
    var id = Format.newID()
    /// The task as it was called then – maybe before MatDo gave it its number.
    var task: String
    var name: String
    var size: Int64
    var madeAt: Date
    /// How often it was sent, counted before each try: with 0 MatDo has never seen it.
    var attempts = 0
    /// How often MatDo stumbled over it (500).
    var failures = 0
    /// The attachments the task had before the first try: never taken for this one.
    var known: [String] = []
    /// Removed again while MatDo may have it already.
    var isRemoved = false
}

/// An attachment as the page of a task shows it.
struct AttachedFile: Identifiable, Equatable, Sendable {
    enum Place: Equatable, Sendable {
        /// On the MatDo server; `file` is its copy on this iPhone, if there is one.
        case server(DoAttachment)
        /// A list on this iPhone: the file itself.
        case here
        /// Waits to be sent.
        case waiting(String)
    }

    let id: String
    let name: String
    let size: Int64
    let at: Date?
    let by: String?
    let place: Place
    /// Only who attached a file removes it.
    let isMine: Bool
    /// The file on this iPhone; nil: it has to be downloaded first.
    let file: URL?
}

/// Where the files of a list are. **A list on this iPhone**: `<list>.files/tasks/<task>/<name>` beside the file of the list – these files are the truth, nothing of
/// them is in the records (FORMAT.md). **A MatDo list**: `<list>.files/waiting/<id>/<name>` until MatDo has them, and in the caches what was downloaded or sent.
struct AttachmentFiles: Sendable {
    let root: URL
    let cache: URL

    /// - Parameter lists: the folder of the lists (nil: only for this run, the tests).
    init(list id: String, lists: URL?) {
        let name = Self.safe(id)
        root = (lists ?? FileManager.default.temporaryDirectory.appendingPathComponent("Lists-\(Format.newID())")).appendingPathComponent(name + ".files", isDirectory: true)
        cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Attachments", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }

    private static func safe(_ id: String) -> String {
        String(id.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
    }

    private var files: FileManager { .default }
    private var tasks: URL { root.appendingPathComponent("tasks", isDirectory: true) }
    private func folder(of task: String) -> URL { tasks.appendingPathComponent(Self.safe(task), isDirectory: true) }

    // MARK: a list on this iPhone

    /// The files of a task, the oldest first.
    func attached(to task: String) -> [AttachedFile] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .creationDateKey, .isRegularFileKey]
        let found = (try? files.contentsOfDirectory(at: folder(of: task), includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        return found.compactMap { url -> AttachedFile? in
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { return nil }
            return AttachedFile(id: "here/" + url.lastPathComponent, name: url.lastPathComponent, size: Int64(values.fileSize ?? 0), at: values.creationDate, by: nil,
                                place: .here, isMine: true, file: url)
        }
        .sorted { ($0.at ?? .distantPast, $0.name) < ($1.at ?? .distantPast, $1.name) }
    }

    /// Moves a file to a task; a second one of the same name becomes "Angebot (2).pdf".
    func attach(_ source: URL, named name: String, to task: String, at moment: Date) throws {
        let folder = folder(of: task)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        var number = 1
        var target = folder.appendingPathComponent(AttachmentRules.diskName(name))
        while files.fileExists(atPath: target.path) {
            number += 1
            target = folder.appendingPathComponent(AttachmentRules.diskName(name, number: number))
        }

        try files.moveItem(at: source, to: target)
        // when it was attached, not when the file was made
        var values = URLResourceValues()
        values.creationDate = moment
        try? target.setResourceValues(values)
    }

    func remove(_ file: URL) throws {
        try files.removeItem(at: file)
    }

    func removeTasks(_ ids: [String]) {
        ids.forEach { try? files.removeItem(at: folder(of: $0)) }
    }

    /// The list has files that are only on this iPhone.
    var hasFiles: Bool {
        ((try? files.contentsOfDirectory(at: tasks, includingPropertiesForKeys: nil)) ?? []).contains { !((try? files.contentsOfDirectory(atPath: $0.path)) ?? []).isEmpty }
    }

    // MARK: on the way to MatDo

    func waiting(_ file: WaitingFile) -> URL {
        root.appendingPathComponent("waiting", isDirectory: true).appendingPathComponent(file.id, isDirectory: true)
            .appendingPathComponent(AttachmentRules.diskName(file.name))
    }

    func keep(_ source: URL, as file: WaitingFile) throws {
        let target = waiting(file)
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.moveItem(at: source, to: target)
    }

    func drop(_ file: WaitingFile) {
        try? files.removeItem(at: waiting(file).deletingLastPathComponent())
    }

    // MARK: what MatDo has

    private func copy(_ attachment: DoAttachment) -> URL {
        cache.appendingPathComponent(Self.safe(attachment.id), isDirectory: true).appendingPathComponent(AttachmentRules.diskName(attachment.name))
    }

    /// The copy on this iPhone; one that did not come whole is none.
    func cached(_ attachment: DoAttachment) -> URL? {
        let url = copy(attachment)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        return size.map(Int64.init) == attachment.size ? url : nil
    }

    func cache(_ bytes: Data, of attachment: DoAttachment) throws -> URL {
        let url = copy(attachment)
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url, options: .atomic)
        return url
    }

    /// MatDo has the file that waited: it is the copy now and is not downloaded again.
    func cache(_ file: WaitingFile, as attachment: DoAttachment) {
        let url = copy(attachment)
        try? files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? files.moveItem(at: waiting(file), to: url)
        drop(file)
    }

    func dropCopy(of attachment: DoAttachment) {
        try? files.removeItem(at: copy(attachment).deletingLastPathComponent())
    }

    /// The copies of attachments that are gone from MatDo go, too.
    func dropCopies(besides ids: Set<String>) {
        let kept = Set(ids.map(Self.safe))
        for name in (try? files.contentsOfDirectory(atPath: cache.path)) ?? [] where !kept.contains(name) {
            try? files.removeItem(at: cache.appendingPathComponent(name))
        }
    }

    /// The list is taken off this iPhone.
    func removeAll() {
        try? files.removeItem(at: root)
        try? files.removeItem(at: cache)
    }
}

/// A file copied for a task before it is attached: what the photo library and the Files app hand over is theirs, and gone again soon.
enum StagedFile {
    /// Not on the main thread: the file may be large, or in iCloud and brought first.
    static func copy(_ source: URL) throws -> URL {
        let isScoped = source.startAccessingSecurityScopedResource()
        defer { if isScoped { source.stopAccessingSecurityScopedResource() } }
        var result: Result<URL, Error>?
        var refused: NSError?
        NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &refused) { url in
            result = Result {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if values.isDirectory == true { throw AttachmentProblem.folder }
                // what is too large is not copied first
                if let problem = AttachmentRules.check(url.lastPathComponent, size: Int64(values.fileSize ?? 0), attached: 0) { throw problem }
                let target = try place(for: url.lastPathComponent)
                try FileManager.default.copyItem(at: url, to: target)
                return target
            }
        }

        switch result {
        case .success(let url)?: return url
        case .failure(let error as AttachmentProblem)?: throw error
        default: throw AttachmentProblem.unreadable
        }
    }

    static func write(_ bytes: Data, named name: String) throws -> URL {
        let target = try place(for: name)
        try bytes.write(to: target)
        return target
    }

    /// The copy was not needed.
    static func discard(_ file: URL) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    private static func place(for name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Attach-\(Format.newID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(AttachmentRules.diskName(name))
    }
}
