import MatKit
import SwiftUI

extension KeywordKind {
    /// The name of the kind, as MatDo's page of the keywords.
    var title: String {
        switch self {
        case .project: return String(localized: "Project")
        case .label: return String(localized: "Label")
        case .priority: return String(localized: "Priority")
        case .section: return String(localized: "Section")
        case .deadline: return String(localized: "Deadline")
        case .description: return String(localized: "Description")
        }
    }

    var example: String {
        switch self {
        case .project: return String(localized: "“Project GARDEN” = #GARDEN")
        case .label: return String(localized: "“Label shopping” = @shopping")
        case .priority: return String(localized: "“Priority 1” or “Priority high” = p1")
        case .section: return String(localized: "“Abschnitt planning” = /planning")
        case .deadline: return String(localized: "“Deadline Friday” = {Friday}")
        case .description: return String(localized: "“Beschreibung …” – the rest is the description")
        }
    }
}

/// The keywords of a list (MatDo's Einstellungen › Schlüsselwörter): words the quick add reads as a kind, e.g. "Projekt EIMER". A list on this iPhone
/// changes them here (synced with MatCloud: those of the account, MatDo on a computer reads them too); a MatDo list shows MatDo's – they are changed in its
/// web. "Try it" reads a line with them.
struct KeywordsView: View {
    let store: ListStore
    @Environment(\.openURL) private var openURL
    @State private var adding: [KeywordKind: String] = [:]
    @State private var trial = ""
    @State private var doomed: Doomed?

    /// The word a swipe is about to take away, with the question before it.
    private struct Doomed {
        let kind: KeywordKind
        let word: String
    }

    var body: some View {
        // read from the list every time: the sync may bring a word while the page is open
        let words = store.data.settings?.keywords ?? [:]
        let editable = store.keepsRecords
        let ready = store.canChangeKeywords
        Form {
            if editable && !ready {
                StatusSections(store: store)
            }

            Section {
                TextField("E.g. Project Home clean the windows", text: $trial, axis: .vertical)
                    .accessibilityIdentifier("tryKeywords")
                if !trial.trimmingCharacters(in: .whitespaces).isEmpty {
                    let result = store.localParse(trial)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(result.title.isEmpty ? trial : result.title)
                            .font(.headline)
                        Text(describe(result))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Try it")
            }

            ForEach(KeywordKind.allCases, id: \.self) { kind in
                Section {
                    ForEach(words[kind] ?? [], id: \.self) { word in
                        Text(word)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                if ready {
                                    // without the role: with it the list takes the row away before the question is answered
                                    Button { doomed = Doomed(kind: kind, word: word) } label: { Label("Delete", systemImage: "trash") }
                                        .tint(.red)
                                }
                            }
                    }

                    if editable {
                        HStack {
                            TextField("New word", text: Binding(get: { adding[kind] ?? "" }, set: { adding[kind] = $0 }))
                                .onSubmit { add(kind) }
                            Button("Add") { add(kind) }
                                .disabled((adding[kind] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        .disabled(!ready)
                    }
                } header: {
                    Text(kind.title)
                } footer: {
                    Text(kind.example)
                }
            }

            if !editable {
                Section {
                    if let server = store.connection.serverURL {
                        Button("Change them in MatDo") {
                            // MatDo's module on MatCloud has its pages under /Do
                            let web = store.isCloud ? server.appendingPathComponent("Do") : server
                            openURL(web.appendingPathComponent("Account").appendingPathComponent("Keywords"))
                        }
                    }
                } footer: {
                    Text("MatDo keeps the keywords of your account: change them in its web under Settings › Keywords.")
                }
            }
        }
        .matReadableWidth()
        .navigationTitle(String(localized: "Keywords"))
        .solidBar()
        .alert(String(localized: "Delete the keyword “\(doomed?.word ?? "")”?"),
               isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), presenting: doomed) { doomed in
            Button("Delete", role: .destructive) {
                store.removeKeyword(doomed.word, doomed.kind)
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func add(_ kind: KeywordKind) {
        if store.addKeyword(adding[kind] ?? "", kind) {
            adding[kind] = ""
        }
    }

    private func describe(_ result: ParseResult) -> String {
        var parts: [String] = []
        if let project = result.project { parts.append("#" + project) }
        if let section = result.section { parts.append("/" + section) }
        parts += result.labels.map { "@" + $0 }
        if let priority = result.priority { parts.append("p\(priority)") }
        if let due = DayText.due(result.dueDate, result.dueTime, result.durationMinutes, today: .today()) { parts.append(due) }

        if let deadline = result.deadline { parts.append("{" + DayText.short(deadline) + "}") }
        if let description = result.description { parts.append(String(localized: "“\(description)”")) }
        return parts.isEmpty ? String(localized: "Nothing recognised") : parts.joined(separator: " · ")
    }
}
