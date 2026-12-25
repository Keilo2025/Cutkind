// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import CoreTransferable
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

@main
struct CutkindApp: App {
    var body: some Scene {
        WindowGroup { Studio().preferredColorScheme(.dark) }
    }
}

enum Ink {
    static let canvas = Color(red: 0.075, green: 0.063, blue: 0.10)
    static let panel = Color(red: 0.133, green: 0.11, blue: 0.17)
    static let rose = Color(red: 0.98, green: 0.73, blue: 0.82)
    static let lilac = Color(red: 0.73, green: 0.66, blue: 0.93)
    static let mint = Color(red: 0.51, green: 0.81, blue: 0.70)
    static let soft = Color(red: 0.76, green: 0.72, blue: 0.81)
}

struct Mark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2).fill(Ink.rose).frame(width: 8, height: 27)
                .rotationEffect(.degrees(28)).offset(x: -7)
            RoundedRectangle(cornerRadius: 2).fill(Ink.lilac).frame(width: 8, height: 17)
                .rotationEffect(.degrees(28)).offset(x: 5, y: -5)
            RoundedRectangle(cornerRadius: 2).fill(Ink.mint).frame(width: 7, height: 7).offset(x: 10, y: 10)
        }
        .frame(width: 34, height: 32)
        .accessibilityHidden(true)
    }
}

struct Studio: View {
    @StateObject private var editor = Editor()
    @Environment(\.scenePhase) private var phase
    @State private var photos = false
    @State private var files = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var openProject = false
    @State private var incoming: URL?
    @State private var confirmation: Editor.Replacement?

    var body: some View {
        ZStack {
            Ink.canvas.ignoresSafeArea()
            Group {
                if editor.selected == nil {
                    Welcome(editor: editor, photos: $photos, files: $files, openProject: $openProject, newEdit: requestNewEdit)
                } else {
                    Workspace(editor: editor, photos: $photos, files: $files, openProject: $openProject, newEdit: requestNewEdit)
                }
            }
            .disabled(editor.busy != nil)
            .accessibilityHidden(editor.busy != nil)
            if let busy = editor.busy {
                ProgressOverlay(message: busy, cancel: editor.cancel)
            }
        }
        .tint(Ink.rose)
        .onAppear { editor.restore() }
        .onOpenURL { url in
            // Files can launch Cutkind before the local draft has been restored.
            editor.restore()
            incoming = url
        }
        .onChange(of: editor.busy == nil && editor.projectSave == nil ? incoming : nil) { _, url in
            guard let url else { return }
            incoming = nil
            editor.pause()
            if editor.selected != nil || editor.recoveryFailed {
                confirmation = .project(url)
            } else {
                editor.replace(with: .project(url))
            }
        }
        .fileImporter(isPresented: $openProject, allowedContentTypes: [.cutkindProject]) { result in
            do { incoming = try result.get() }
            catch { editor.problem = error.localizedDescription }
        }
        .sheet(item: $editor.projectSave) { save in
            ProjectSavePicker(url: save.file.url) { saved in
                editor.projectSave = nil
                if saved, let next = save.next { editor.replace(with: next) }
            }
            .onDisappear { save.file.discard() }
        }
        .onChange(of: phase) { _, state in if state != .active { editor.pause() } }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification)) { note in
            guard let item = note.object as? AVPlayerItem, item === editor.player.currentItem else { return }
            editor.pause()
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            editor.problem = error?.localizedDescription ?? "Can’t play this clip."
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { note in
            if let item = note.object as? AVPlayerItem, item === editor.player.currentItem, editor.playing {
                editor.seek(editor.draft.duration - 1)
            }
        }
        .photosPicker(isPresented: $photos, selection: $picked, maxSelectionCount: 20,
                      selectionBehavior: .ordered, matching: .videos, preferredItemEncoding: .current)
        .onChange(of: picked) { _, items in
            if !items.isEmpty { picked = []; editor.addPhotos(items) }
        }
        .fileImporter(isPresented: $files, allowedContentTypes: [.movie], allowsMultipleSelection: true) {
            do { editor.addFiles(try $0.get()) } catch { editor.problem = error.localizedDescription }
        }
        .sheet(item: $editor.exported) { result in
            ExportSheet(url: result.url, vertical: editor.draft.vertical)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .onChange(of: editor.exported?.url) { previous, _ in
            // A full-screen share extension can cover the sheet while it still needs the MP4.
            if let previous { try? FileManager.default.removeItem(at: previous) }
        }
        .confirmationDialog(replacingWithProject ? "Open this project?" : "Start a new edit?",
                            isPresented: Binding(get: { confirmation != nil },
                                                 set: { if !$0 { confirmation = nil } }),
                            titleVisibility: .visible, presenting: confirmation) { action in
            if editor.selected != nil {
                Button(replacingWithProject ? "Save to Files and open" : "Save to Files and start new edit") {
                    editor.saveProject(then: action)
                }
            }
            Button(replacingWithProject ? "Open project" : "Start new edit", role: .destructive) {
                editor.replace(with: action)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This replaces your current draft on this \(UIDevice.current.model). Your original videos stay untouched.")
        }
        .alert("Cutkind", isPresented: Binding(get: { editor.problem != nil },
                                               set: { if !$0 { editor.problem = nil } })) {
            Button("OK") { editor.problem = nil }
        } message: { Text(editor.problem ?? "") }
    }

    private func requestNewEdit() {
        editor.pause()
        confirmation = .newEdit
    }

    private var replacingWithProject: Bool {
        if case .project = confirmation { return true }
        return false
    }
}

// Give Files the prepared URL directly, without loading a video-sized file wrapper.
private struct ProjectSavePicker: UIViewControllerRepresentable {
    let url: URL
    let finish: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let finish: (Bool) -> Void
        init(finish: @escaping (Bool) -> Void) { self.finish = finish }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finish(!urls.isEmpty)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            finish(false)
        }
    }
}

private struct ProgressOverlay: View {
    let message: String
    let cancel: () -> Void
    @State private var visible = false
    var body: some View {
        ZStack {
            Color.black.opacity(0.56).ignoresSafeArea()
            VStack(spacing: 16) {
                ProgressView().controlSize(.large)
                Text(message).font(.headline)
                if message != "Opening your edit" {
                    Button("Cancel", action: cancel).frame(minHeight: 44)
                }
            }
            .padding(28).background(Ink.panel, in: RoundedRectangle(cornerRadius: 25))
        }
        .opacity(visible ? 1 : 0)
        .task {
            try? await Task.sleep(for: .milliseconds(220))
            visible = true
        }
    }
}

private struct Welcome: View {
    @ObservedObject var editor: Editor
    @Binding var photos: Bool
    @Binding var files: Bool
    @Binding var openProject: Bool
    let newEdit: () -> Void
    @State private var day = Sample.poster(0)
    @State private var night = Sample.poster(1)
    @State private var showingHelp = false

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 20) {
                    HStack(spacing: 9) {
                        Mark()
                        Text("Cutkind").font(.title2.bold())
                        Spacer()
                        Button("Cutkind Help", systemImage: "questionmark.circle") { showingHelp = true }
                            .labelStyle(.iconOnly).font(.title3).frame(minWidth: 44, minHeight: 44)
                        if editor.canUndo {
                            Button("Undo", systemImage: "arrow.uturn.backward") { editor.undo() }.frame(minHeight: 44)
                        }
                        if editor.canRedo {
                            Button("Redo", systemImage: "arrow.uturn.forward") { editor.undo(true) }.frame(minHeight: 44)
                        }
                    }
                    Spacer(minLength: 0)
                    ZStack {
                        Image(uiImage: night).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                            .rotationEffect(.degrees(11)).offset(x: 54, y: -8)
                        Image(uiImage: day).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                            .shadow(color: .black.opacity(0.5), radius: 12)
                            .rotationEffect(.degrees(-9)).offset(x: -49, y: 8)
                    }
                    .frame(height: min(proxy.size.height * 0.33, 290))
                    .padding(.vertical, 18).accessibilityHidden(true)
                    Spacer(minLength: 4)
                    if editor.recoveryFailed {
                        Text("Can’t open your draft").font(.title.bold())
                        Text("Your draft hasn’t been replaced. Reopen Cutkind to retry or start a new edit.")
                            .foregroundStyle(Ink.soft)
                        Button("Start new edit", action: newEdit).frame(minHeight: 50)
                    } else {
                        VStack(spacing: 9) {
                            Text("Start an edit").font(.largeTitle.bold())
                            Text("Choose videos in the order you want them to play.").foregroundStyle(Ink.soft)
                                .frame(maxWidth: 293)
                        }
                        VStack(spacing: 12) {
                            Button { photos = true } label: {
                                Label("Add from Photos", systemImage: "photo.stack").primaryAction()
                            }
                            Button { files = true } label: {
                                Label("Browse Files", systemImage: "folder").secondaryAction()
                            }
                            Button { openProject = true } label: {
                                Label("Open Project", systemImage: "doc").secondaryAction()
                            }
                            Button { editor.sample() } label: {
                                Label("Try a sample edit", systemImage: "play.circle")
                                    .font(.subheadline.weight(.semibold)).frame(minHeight: 48)
                            }.accessibilityIdentifier("sample")
                        }.padding(.top, 8)
                    }
                    Spacer(minLength: 0)
                    Label("Draft autosaves on this \(UIDevice.current.model)", systemImage: "lock")
                        .font(.footnote).foregroundStyle(Ink.soft)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 26).padding(.vertical, 16)
                .frame(minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .sheet(isPresented: $showingHelp) { HelpGuide() }
    }
}

extension View {
    func primaryAction() -> some View {
        font(.headline).frame(maxWidth: .infinity, minHeight: 56)
            .background(Ink.rose, in: Capsule()).foregroundStyle(Ink.canvas)
    }
    func secondaryAction() -> some View {
        font(.headline).frame(maxWidth: .infinity, minHeight: 56)
            .background(Ink.panel, in: Capsule()).foregroundStyle(.white)
    }
}

// Offer an MP4 file to video extensions, even when they don't accept a generic URL.
// https://developer.apple.com/documentation/coretransferable/filerepresentation
struct ExportedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .mpeg4Movie) { movie in
            SentTransferredFile(movie.url)
        }
    }
}

enum ShareDestination: String, CaseIterable {
    case tiktok = "TikTok", youtube = "YouTube", instagram = "Instagram", facebook = "Facebook", x = "X"

    var url: URL {
        switch self {
        case .tiktok: URL(string: "https://www.tiktok.com/upload")!
        case .youtube: URL(string: "https://www.youtube.com/upload")!
        case .instagram: URL(string: "https://www.instagram.com/")!
        case .facebook: URL(string: "https://www.facebook.com/")!
        case .x: URL(string: "https://x.com/compose/post")!
        }
    }
}

private struct ExportSheet: View {
    let url: URL
    let vertical: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var error: String?
    @State private var saving = false
    @State private var saved = false
    var body: some View {
        ScrollView {
            VStack(spacing: 15) {
                Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(Ink.mint)
                Text("Your video is ready").font(.title2.bold())
                Text("MP4  ·  \(vertical ? "1080 × 1920" : "1920 × 1080")  ·  30 fps")
                    .font(.subheadline).foregroundStyle(Ink.soft)
                Button { Task { await save() } } label: {
                    Label(saved ? "Saved to Photos" : saving ? "Saving…" : "Save to Photos",
                          systemImage: saved ? "checkmark" : "square.and.arrow.down").primaryAction()
                }.disabled(saving || saved)
                ShareLink(item: ExportedMovie(url: url),
                          preview: SharePreview(url.lastPathComponent, image: Image(systemName: "film"))) {
                    Label("Share or save to Files", systemImage: "square.and.arrow.up").secondaryAction()
                }
                .accessibilityIdentifier("shareMovie")
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text(saved ? "Open a service" : "Save to Photos and open").font(.headline)
                    Text("Sign in if needed, then select the video from Photos and review your post.")
                        .font(.subheadline).foregroundStyle(Ink.soft)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130))], spacing: 8) {
                        ForEach(ShareDestination.allCases, id: \.self) { destination in
                            Button {
                                Task { await open(destination) }
                            } label: {
                                Label(destination.rawValue, systemImage: "arrow.up.right")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(Ink.panel, in: Capsule())
                            }
                            .foregroundStyle(Ink.rose)
                            .accessibilityIdentifier("shareTo" + destination.rawValue)
                            .accessibilityHint(saved ? "Opens the service." : "Saves a copy to Photos and opens the service.")
                        }
                    }
                    .disabled(saving)
                }
                if let error { Text(error).font(.callout).foregroundStyle(Ink.rose) }
                Button("Done") { dismiss() }.frame(minHeight: 44).disabled(saving)
            }.padding(24).padding(.top, 10)
        }
        .interactiveDismissDisabled(saving)
    }

    private func open(_ destination: ShareDestination) async {
        guard !saving else { return }
        if !saved { await save() }
        guard saved else { return }
        error = nil
        openURL(destination.url) { accepted in
            if !accepted { error = "Couldn’t open \(destination.rawValue). Your video is in Photos." }
        }
    }

    private func save() async {
        guard !saved, !saving else { return }
        saving = true
        defer { saving = false }
        let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard permission == .authorized || permission == .limited else {
            error = "Allow Cutkind to add videos in Settings, or save to Files."
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            error = nil
            saved = true
        } catch { self.error = error.localizedDescription }
    }
}
