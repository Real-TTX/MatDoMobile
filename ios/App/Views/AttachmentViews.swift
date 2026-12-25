import AVFoundation
import MatKit
import PhotosUI
import QuickLook
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// The attachments on the page of a task: what is being chosen, brought, looked at or removed. It belongs to the page – the rows of a list come and go.
@MainActor
@Observable
final class AttachmentDesk {
    var isPickingFiles = false
    var isPickingPhotos = false
    var isTakingPhoto = false
    var asksForCamera = false
    var photos: [PhotosPickerItem] = []
    /// Files are being copied into the app; one of iCloud takes a while.
    private(set) var isCopying = false
    /// The one that is being downloaded to be shown.
    private(set) var opening: String?
    /// Shown by QuickLook.
    var preview: URL?
    var openProblem: String?
    /// The question before one is removed.
    var doomed: AttachedFile?

    static var hasCamera: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func takePhoto() {
        // refused once, iOS shows only a black picture
        if [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video)) { asksForCamera = true } else { isTakingPhoto = true }
    }

    /// One after the other; one that cannot be attached does not keep the others back. It goes on when the page is closed.
    func attach<Source: Sendable>(_ sources: [Source], to id: String, in store: ListStore, name: @escaping (Source) -> String,
                                  copy: @escaping @Sendable (Source) async throws -> URL) {
        guard !sources.isEmpty else { return }
        isCopying = true
        Task {
            for source in sources {
                do {
                    let file = try await Task.detached { try await copy(source) }.value
                    try store.attach(file, named: file.lastPathComponent, to: id)
                } catch {
                    store.tellNotAttached(name(source), ErrorText.of(attaching: error))
                }
            }

            isCopying = false
        }
    }

    func open(_ attached: AttachedFile, in store: ListStore) {
        guard opening == nil else { return }
        if let file = attached.file {
            preview = file
            return
        }

        opening = attached.id
        Task {
            do {
                preview = try await store.file(of: attached)
            } catch {
                openProblem = ErrorText.of(opening: error)
            }

            opening = nil
        }
    }
}

/// The section "Attachments" of a task: a tap shows one (from there it is shared or saved), a swipe or a long press removes it, the last row attaches more.
/// Where nothing can be attached – a list in MatCloud, an older MatDo – it stands only as long as there is something in it.
struct AttachmentsSection: View {
    let desk: AttachmentDesk
    let store: ListStore
    let taskID: String

    var body: some View {
        let attached = store.attachments(of: taskID)
        if store.takesFiles || !attached.isEmpty {
            Section {
                ForEach(attached) { row($0) }
                if store.takesFiles { addMenu }
            } header: {
                Text("Attachments")
            } footer: {
                if store.isCloud { Text("Attachments stay on this iPhone.") }
            }
        }
    }

    private func row(_ attached: AttachedFile) -> some View {
        Button {
            desk.open(attached, in: store)
        } label: {
            HStack(spacing: 12) {
                AttachmentIcon(name: attached.name, file: attached.file)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: attached.name)
                        .foregroundStyle(Color.primary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Text(verbatim: details(attached))
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
                Spacer(minLength: 0)
                if desk.opening == attached.id || store.sendingFile == attached.id {
                    ProgressView()
                } else if case .waiting = attached.place {
                    Image(systemName: "clock").foregroundStyle(Color.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("attachment")
        // no `role: .destructive`: the list would take the row away before the question is answered
        .swipeActions {
            if attached.isMine { removeButton(attached).tint(.red) }
        }
        .contextMenu {
            if attached.isMine { removeButton(attached) }
        }
    }

    private func removeButton(_ attached: AttachedFile) -> some View {
        Button {
            desk.doomed = attached
        } label: {
            Label("Remove", systemImage: "trash")
        }
        .accessibilityIdentifier("removeAttachment")
    }

    /// "184 KB · Anna · 25 Dec 2026 18:30", or what a file waits for.
    private func details(_ attached: AttachedFile) -> String {
        let size = AttachmentText.size(attached.size)
        if case .waiting(let id) = attached.place {
            return size + " · " + (store.sendingFile == id ? String(localized: "Uploading …") : String(localized: "Waits for the connection"))
        }

        return [size, attached.by, attached.at.map { DayText.moment($0) }].compactMap { $0 }.joined(separator: " · ")
    }

    private var addMenu: some View {
        Menu {
            if AttachmentDesk.hasCamera {
                Button { desk.takePhoto() } label: { Label("Take photo", systemImage: "camera") }
            }
            Button { desk.isPickingPhotos = true } label: { Label("Choose photos", systemImage: "photo.on.rectangle") }
                .accessibilityIdentifier("attachPhotos")
            Button { desk.isPickingFiles = true } label: { Label("Choose files", systemImage: "folder") }
                .accessibilityIdentifier("attachFiles")
        } label: {
            HStack {
                Label("Attach file", systemImage: "paperclip")
                Spacer(minLength: 0)
                if desk.isCopying { ProgressView() }
            }
            .contentShape(Rectangle())
        }
        .disabled(desk.isCopying)
        .accessibilityIdentifier("attach")
    }
}

/// What the attachments show over the page: the choice of files and photos, the camera, a file, the question before one is removed.
struct AttachmentSheets: ViewModifier {
    @Bindable var desk: AttachmentDesk
    let store: ListStore
    let taskID: String
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $desk.isPickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let files) = result { attach(files) }
            }
            .photosPicker(isPresented: $desk.isPickingPhotos, selection: $desk.photos, matching: .any(of: [.images, .videos]), preferredItemEncoding: .compatible)
            .onChange(of: desk.photos) { _, picked in
                guard !picked.isEmpty else { return }
                desk.photos = []
                desk.attach(picked, to: taskID, in: store, name: { _ in String(localized: "Photo") }) { photo in
                    guard let media = try await photo.loadTransferable(type: PickedMedia.self) else { throw AttachmentProblem.unreadable }
                    return media.file
                }
            }
            .fullScreenCover(isPresented: $desk.isTakingPhoto) {
                CameraView { image in
                    desk.isTakingPhoto = false
                    guard let image else { return }
                    let name = PhotoName.of(Date())
                    desk.attach([image], to: taskID, in: store, name: { _ in name }) { image in
                        guard let bytes = image.jpegData(compressionQuality: 0.85) else { throw AttachmentProblem.unreadable }
                        return try StagedFile.write(bytes, named: name)
                    }
                }
                .ignoresSafeArea()
            }
            .quickLookPreview($desk.preview, in: store.attachments(of: taskID).compactMap(\.file))
            .alert(String(localized: "The file cannot be opened"), isPresented: Binding(get: { desk.openProblem != nil }, set: { if !$0 { desk.openProblem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(desk.openProblem ?? "")
            }
            .alert(String(localized: "MatDo may not use the camera"), isPresented: $desk.asksForCamera) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Allow it in the settings.")
            }
            .confirmationDialog(String(localized: "Remove “\(desk.doomed?.name ?? "")”?"),
                                isPresented: Binding(get: { desk.doomed != nil }, set: { if !$0 { desk.doomed = nil } }),
                                titleVisibility: .visible, presenting: desk.doomed) { attached in
                Button("Remove", role: .destructive) { store.detach(attached, from: taskID) }
                    .accessibilityIdentifier("confirmRemove")
            }
            #if DEBUG
            .onChange(of: desk.isPickingFiles) { _, isPicking in
                // the tours: the Files app of the simulator has nothing to choose
                if isPicking, let files = SampleFiles.make() {
                    desk.isPickingFiles = false
                    attach(files)
                }
            }
            #endif
    }

    private func attach(_ files: [URL]) {
        desk.attach(files, to: taskID, in: store, name: \.lastPathComponent) { try StagedFile.copy($0) }
    }
}

/// A picture or a film of the photo library as a file of our own: the one iOS hands over is gone again when this returns.
private struct PickedMedia: Transferable {
    let file: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { PickedMedia(file: try StagedFile.copy($0.file)) }
        FileRepresentation(importedContentType: .image) { PickedMedia(file: try StagedFile.copy($0.file)) }
    }
}

/// "Photo 2026-12-25 18.30.12.jpg": a picture of the camera has no name.
enum PhotoName {
    static func of(_ moment: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return String(localized: "Photo") + " " + format.string(from: moment) + ".jpg"
    }
}

/// iOS's camera: one photo.
private struct CameraView: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ camera: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void

        init(done: @escaping (UIImage?) -> Void) {
            self.done = done
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            done(nil)
        }
    }
}

/// A small picture of the file when it is on this iPhone, else a symbol of its kind.
private struct AttachmentIcon: View {
    let name: String
    let file: URL?
    @Environment(\.displayScale) private var scale
    @State private var picture: UIImage?
    private static let side: CGFloat = 40

    var body: some View {
        Group {
            if let picture {
                Image(uiImage: picture)
                    .resizable()
                    .scaledToFill()
                    .frame(width: Self.side, height: Self.side)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    // a white page has no edge on a white row
                    .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color(.separator), lineWidth: 0.5) }
            } else {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(MatTheme.doRedText)
                    .frame(width: Self.side, height: Self.side)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .accessibilityHidden(true)
        .task(id: file) {
            guard let file else { return picture = nil }
            let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: Self.side, height: Self.side), scale: scale, representationTypes: .thumbnail)
            picture = (try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request))?.uiImage
        }
    }

    private var symbol: String {
        guard let type = name.lastIndex(of: ".").flatMap({ UTType(filenameExtension: String(name[name.index(after: $0)...])) }) else { return "doc" }
        let kinds: [(UTType, String)] = [(.image, "photo"), (.audiovisualContent, "film"), (.audio, "waveform"), (.pdf, "doc.richtext"), (.archive, "doc.zipper"),
                                         (.spreadsheet, "tablecells"), (.presentation, "rectangle.on.rectangle"), (.text, "doc.text")]
        return kinds.first { type.conforms(to: $0.0) }?.1 ?? "doc"
    }
}

#if DEBUG
/// `MATDO_SAMPLE_FILES=1`: "Choose files" takes a letter, a picture and a program, which is refused.
private enum SampleFiles {
    static func make() -> [URL]? {
        guard ProcessInfo.processInfo.environment["MATDO_SAMPLE_FILES"] == "1" else { return nil }
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let letter = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            ("Angebot Gartenzaun" as NSString).draw(at: CGPoint(x: 60, y: 80), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 28)])
            for line in 0 ..< 14 {
                UIColor.systemGray3.setFill()
                context.fill(CGRect(x: 60, y: 150 + line * 32, width: line % 4 == 3 ? 260 : 470, height: 10))
            }
        }
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 600)).jpegData(withCompressionQuality: 0.8) { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
            UIColor.systemGreen.setFill()
            context.fill(CGRect(x: 0, y: 360, width: 900, height: 240))
            UIColor.brown.setFill()
            for post in 0 ..< 9 { context.fill(CGRect(x: 40 + post * 95, y: 250, width: 40, height: 230)) }
        }
        return [("Angebot Gartenzaun.pdf", letter), ("Zaun hinten links.jpg", picture), ("setup.exe", Data("MZ".utf8))]
            .compactMap { try? StagedFile.write($0.1, named: $0.0) }
    }
}
#endif
