import Foundation
import MatKit

/// MatDo's API for apps, `/api/apps/v1` (MatDoDesktop `docs/MATDO-API.md`): the sign-in of the device in the browser (`device/start` + `device/poll`,
/// MatKit's `DeviceSignIn`, client `matdo-ios`), `me`, the change feed, the calls of the tasks, projects, sections, labels and comments, `parse` for the
/// live marks, the members of a team project and `events` (Server-Sent Events). Bodies are MatDo Desktop's format; ids are MatDo's numbers as text.
/// **MatDo's module on MatCloud** (MatDesign `docs/PRODUCT-MODULES.md` section 4): the same calls at `<cloud>/api/v1/do` (`cloud(server:token:…)`) with
/// the device token of MatCloud's app `do` and `X-MatCloud-Protocol: 1` on every request – the sign-in stays MatCloud's (no `device/start` there).
struct MatDoAPI: Sendable {
    let client: MatClient
    /// Sent with every request (MatCloud: its protocol header and the user agent).
    let headers: [String: String]

    init(server: URL, token: String?, session: URLSession = .shared) {
        self.init(base: Self.apiBase(server), token: token, session: session)
    }

    /// The API at another base address, with headers of its own.
    init(base: URL, token: String?, headers: [String: String] = [:], session: URLSession = .shared) {
        client = MatClient(baseURL: base, token: token, session: session)
        self.headers = headers
    }

    /// MatDo's module on a MatCloud: `<cloud>/api/v1/do`, the cloud's device token, `X-MatCloud-Protocol` (its device routes refuse a request without it).
    static func cloud(server: URL, token: String?, userAgent: String, session: URLSession = .shared) -> MatDoAPI {
        MatDoAPI(base: cloudBase(server), token: token,
                 headers: [MatCloudClient.protocolHeader: String(MatCloudClient.protocolVersion), "User-Agent": userAgent], session: session)
    }

    /// `https://do.example.com` → `https://do.example.com/api/apps/v1`
    static func apiBase(_ server: URL) -> URL {
        server.appendingPathComponent("api").appendingPathComponent("apps").appendingPathComponent("v1")
    }

    /// `https://cloud.example.com` → `https://cloud.example.com/api/v1/do`
    static func cloudBase(_ server: URL) -> URL {
        server.appendingPathComponent("api").appendingPathComponent("v1").appendingPathComponent("do")
    }

    /// A request of this API: the token, JSON, and the headers of this API.
    func request(_ path: String, method: String = "GET", query: [URLQueryItem] = [], json: Data? = nil) -> URLRequest {
        var request = client.request(path, method: method, query: query, json: json)
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }

        return request
    }

    /// Any call: its JSON answer, nil for 204 or an empty body.
    func call(_ method: String, _ path: String, query: [URLQueryItem] = [], body: JSONValue? = nil) async throws -> JSONValue? {
        let request = self.request(path, method: method, query: query, json: body?.encoded())
        let (data, _) = try await client.send(request)
        guard !data.isEmpty else {
            return nil
        }

        return try JSONValue.parse(data)
    }

    func me() async throws -> MatDoMe {
        guard let value = try await call("GET", "me") else {
            throw MatAPIError(status: 0, message: "Empty answer.")
        }

        return MatDoMe(json: value)
    }

    /// The keys the records had in the general sync of MatCloud's app `do` before its module moved them into MatDo (`GET legacy-ids`), with their MatDo
    /// ids; `kind` is project, section, label or task. Empty when nothing was moved, and after 90 days.
    func legacyIDs() async throws -> [LegacyID] {
        (try await call("GET", "legacy-ids")?.array ?? []).compactMap { entry in
            guard let kind = entry["kind"]?.string, let old = entry["old"]?.text, let id = entry["id"]?.text else { return nil }
            return LegacyID(kind: kind.lowercased(), old: old, id: id)
        }
    }

    /// Whose token it is, asked for right after the sign-in: only the id tells two accounts of one name apart, and the token of one must never go to the list of the
    /// other. Asked again a few times when the network or the server fails for a moment; without an answer the sign-in has failed.
    func account(pause: Double = 1) async throws -> MatDoMe {
        for _ in 0 ..< 2 {
            do {
                return try await me()
            } catch where (error as? MatAPIError)?.isPassing ?? (MatProblem(error) == .unreachable) {
                try await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
            }
        }

        return try await me()
    }

    /// The changes after a cursor (none: everything).
    func changes(since cursor: String?) async throws -> MatDoChanges {
        let query = cursor.map { [URLQueryItem(name: "since", value: $0)] } ?? []
        guard let value = try await call("GET", "changes", query: query) else {
            throw MatAPIError(status: 0, message: "Empty answer.")
        }

        return MatDoChanges(json: value)
    }

    /// What MatDo's parser reads in a text (the live marks of the quick add).
    func parse(_ text: String) async throws -> ParsePreview {
        let value = try await call("POST", "parse", body: ["text": .string(text)])
        return ParsePreview(json: value ?? .null)
    }

    func members(project id: String) async throws -> [(id: String, name: String)] {
        let value = try await call("GET", "projects/\(id)/members")
        return (value?.array ?? []).compactMap { member in
            guard let id = member["id"]?.text else { return nil }
            return (id, member["name"]?.string ?? id)
        }
    }

    /// Completed tasks older than what the feed carries, newest first.
    func completed(before: Date?, limit: Int = 100) async throws -> [DoTask] {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let before {
            query.append(URLQueryItem(name: "before", value: ISODate.format(before)))
        }

        let value = try await call("GET", "tasks/completed", query: query)
        return (value?.array ?? value?["tasks"]?.array ?? []).compactMap { DoTask(json: $0) }
    }

    /// Attaches a file: its bytes are the body, its name stands in the query. Answers the task with its attachments.
    func attach(_ bytes: Data, named name: String, to task: String) async throws -> DoTask {
        var request = self.request("tasks/\(task)/attachments", method: "POST", query: [URLQueryItem(name: "name", value: name)])
        request.httpBody = bytes
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (data, _) = try await client.send(request)
        guard let saved = DoTask(json: try JSONValue.parse(data)) else {
            throw MatAPIError(status: 0, message: "Empty answer.")
        }

        return saved
    }

    /// The bytes of an attachment.
    func attachment(_ id: String) async throws -> Data {
        try await client.send(request("attachments/\(id)")).0
    }

    /// `events`: calls `changed` for each `event: changed` until the stream ends or the task is cancelled.
    func events(_ changed: @Sendable () async -> Void) async throws {
        var request = self.request("events")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 90
        let (bytes, response) = try await client.session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw MatAPIError(status: status, message: HTTPURLResponse.localizedString(forStatusCode: status))
        }

        for try await line in bytes.lines {
            if line.hasPrefix("event:"), line.dropFirst(6).trimmingCharacters(in: .whitespaces) == "changed" {
                await changed()
            }
        }
    }
}

/// One entry of `GET legacy-ids`: the key a record had in the general sync of MatCloud's app `do`, and its MatDo id.
struct LegacyID: Equatable, Sendable {
    var kind: String
    var old: String
    var id: String
}

/// `GET me`: the person and what their MatDo can do.
struct MatDoMe: Codable, Equatable, Sendable {
    var id: String?
    var name: String?
    var email: String?
    var timeZone: String?
    var today: String?
    var features: [String]
    var keywords: JSONValue?

    init(json: JSONValue) {
        id = json["id"]?.text
        name = json["name"]?.string
        email = json["email"]?.string
        timeZone = json["timeZone"]?.string
        today = json["today"]?.string
        features = (json["features"]?.array ?? []).compactMap(\.string)
        keywords = json["keywords"]
    }

    func has(_ feature: String) -> Bool { features.contains(feature) }
}

/// `GET changes`: everything (`full`) or what changed after the cursor.
struct MatDoChanges: Sendable {
    var full: Bool
    var projects: [DoProject]
    var labels: [DoLabel]
    var tasks: [DoTask]
    var settings: DoSettings?
    var deleted: [(kind: String, id: String)]
    var cursor: String?

    init(json: JSONValue) {
        full = json["full"]?.bool ?? false
        projects = (json["projects"]?.array ?? []).compactMap { DoProject(json: $0) }
        labels = (json["labels"]?.array ?? []).compactMap { DoLabel(json: $0) }
        tasks = (json["tasks"]?.array ?? []).compactMap { DoTask(json: $0) }
        settings = json["settings"]?.object.map(DoSettings.init(fields:))
        deleted = (json["deleted"]?.array ?? []).compactMap { entry in
            guard let kind = entry["kind"]?.string, let id = entry["id"]?.text else { return nil }
            return (kind, id)
        }
        cursor = json["cursor"]?.text
    }
}

/// What a parser read in the text of the quick add: the task as it would be and where its parts stand (the marks).
struct ParsePreview: Equatable, Sendable {
    struct Mark: Equatable, Sendable {
        let start: Int
        let length: Int
        let kind: TokenKind
    }

    var content = ""
    var dueDate: LocalDate?
    var dueTime: LocalTime?
    var durationMinutes: Int?
    var recurrence: String?
    var recurrenceText: String?
    var priority: Int?
    var projectName: String?
    var sectionName: String?
    var labels: [String] = []
    var deadline: LocalDate?
    var description: String?
    var marks: [Mark] = []

    init(json: JSONValue) {
        content = json["content"]?.string ?? ""
        dueDate = json["dueDate"]?.string.flatMap(LocalDate.init(iso:))
        dueTime = json["dueTime"]?.string.flatMap { LocalTime(text: $0) }
        durationMinutes = json["durationMinutes"]?.int.map(Int.init)
        recurrence = json["recurrence"]?.string
        recurrenceText = json["recurrenceText"]?.string
        priority = json["priority"]?.int.map(Int.init)
        projectName = json["projectName"]?.string
        sectionName = json["sectionName"]?.string
        labels = (json["labels"]?.array ?? []).compactMap(\.string)
        deadline = json["deadlineDate"]?.string.flatMap(LocalDate.init(iso:))
        description = json["description"]?.string
        marks = (json["marks"]?.array ?? []).compactMap { mark in
            guard let start = mark["start"]?.int, let length = mark["length"]?.int, let kind = mark["kind"]?.string.flatMap(TokenKind.init(name:)) else {
                return nil
            }

            return Mark(start: Int(start), length: Int(length), kind: kind)
        }
    }

    /// The result of the local parser in the same shape.
    init(_ result: ParseResult) {
        content = result.title
        dueDate = result.dueDate
        dueTime = result.dueTime
        durationMinutes = result.durationMinutes
        recurrence = result.recurrence
        recurrenceText = result.recurrenceText
        priority = result.priority
        projectName = result.project
        sectionName = result.section
        labels = result.labels
        deadline = result.deadline
        description = result.description
        marks = result.tokens.map { Mark(start: $0.start, length: $0.length, kind: $0.kind) }
    }
}
