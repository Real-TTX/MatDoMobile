import MatKit
import SwiftUI

/// "Über": the one place that says "MatDo iOS", who makes it, what becomes of the tasks, and the pages of the maker (App Store Connect has the same addresses).
struct AboutView: View {
    static let privacyPolicy = URL(string: "https://matthix.de/datenschutz")!
    static let help = URL(string: "https://matthix.de/app-support")!
    static let imprint = URL(string: "https://matthix.de/impressum")!

    var body: some View {
        Form {
            Section {
                LabeledContent("App") { Text(verbatim: "MatDo iOS") }
                LabeledContent("Version", value: SettingsView.version)
            } footer: {
                Text(verbatim: "© 2026 Matthias Schmoldt")
            }

            Section {
                Text("No advertising, no tracking, no analytics. Your tasks are on this iPhone, in MatCloud (run by the maker of MatDo) or on your own server, depending on what you connect.")
                Link("Privacy policy", destination: Self.privacyPolicy)
                    .accessibilityIdentifier("privacyPolicy")
            } header: {
                Text("Privacy")
            }

            Section {
                Link(destination: Self.help) {
                    Label("Help and support", systemImage: "questionmark.circle")
                }
                Link(destination: Self.imprint) {
                    Label("Imprint", systemImage: "info.circle")
                }
            }
        }
        .matReadableWidth()
        .navigationTitle(Text("About"))
        .navigationBarTitleDisplayMode(.inline)
        .solidBar()
    }
}
