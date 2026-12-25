// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import PhotosUI
import SwiftUI

@MainActor
final class Editor: ObservableObject {
    struct Export: Identifiable {
        let id = UUID()
        let url: URL
    }
    enum Replacement {
        case newEdit
        case project(URL)
    }

    struct ProjectSave: Identifiable {
        let id = UUID()
        let file: ProjectFile
        let next: Replacement?
    }

    private struct Snapshot {
        var draft: Timeline
        var frame: Int
    }

    @Published private(set) var draft = Timeline()
    @Published private(set) var frame = 0
    @Published private(set) var playing = false
    @Published private(set) var busy: String?
    @Published private(set) var recoveryFailed = false
    @Published var problem: String?
    @Published var exported: Export?
    @Published var projectSave: ProjectSave?

    let player = AVPlayer()
    let store: DraftStore
    private var movie: Movie?
    private var timer: Any?
    private var playerStatus: NSKeyValueObservation?
    private var history: [Snapshot] = []
    private var future: [Snapshot] = []
    private var operation: Task<Void, Never>?
    private var loaded = false

    init() {
        var root = URL.applicationSupportDirectory.appending(path: "Cutkind")
        #if DEBUG
        // UI tests have their own autosave, including when run on a developer's phone.
        if ProcessInfo.processInfo.arguments.contains("-test-draft") {
            root = URL.temporaryDirectory.appending(path: "CutkindUITest")
            if ProcessInfo.processInfo.arguments.contains("-fresh") {
                try? FileManager.default.removeItem(at: root)
            }
        }
        #endif
        store = DraftStore(root: root)
    }

    var index: Int { draft.index(at: frame) }
    var selected: Clip? { draft.clips.isEmpty ? nil : draft.clips[index] }
    var selectedSource: Movie.Source? { movie?.sources[index] }
    var canSplit: Bool { selected != nil && frame > draft.start(index) + (selected?.overlap ?? 0) && frame < draft.start(index + 1) }
    var canUndo: Bool { !history.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    func waveform(columns: Int, progress: @escaping @MainActor ([Float]) -> Void) async throws -> [Float] {
        guard let movie else { return [] }
        return try await Waveform.read(movie, frames: draft.duration, columns: columns, progress: progress)
    }

    func restore() {
        guard !loaded else { return }
        loaded = true
        timer = player.addPeriodicTimeObserver(forInterval: .frame(1), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        run("Opening your edit") {
            do {
                try self.store.prepare()
                let saved = try self.store.read()
                try await self.apply(Snapshot(draft: saved, frame: 0), persist: false)
                try? self.store.collectUnusedMedia(keeping: saved)
            } catch {
                self.recoveryFailed = true
                throw error
            }
        }
    }

    func pause() {
        player.pause()
        playing = false
    }

    func seek(_ target: Int) {
        pause()
        frame = min(max(target, 0), max(0, draft.duration - 1))
        player.seek(to: .frame(frame), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func playPause() {
        if playing { pause(); return }
        if frame >= draft.duration - 1 { seek(0) }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        playing = true
        player.play()
    }

    private func tick() {
        guard playing else { return }
        let time = player.currentTime().convertScale(CMTimeScale(Timeline.fps), method: .roundTowardZero)
        guard time.isNumeric else { return }
        if time >= .frame(draft.duration) {
            seek(draft.duration - 1)
        } else {
            frame = max(Int(time.value), 0)
        }
    }

    private func run(_ message: String, job: @escaping @MainActor () async throws -> Void) {
        guard busy == nil else { return }
        pause()
        busy = message
        operation = Task {
            defer { busy = nil; operation = nil }
            do { try await job() }
            catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }

    func cancel() { operation?.cancel() }

    // Prepare the next graph and save atomically before replacing the active edit.
    private func apply(_ snapshot: Snapshot, persist: Bool = true) async throws {
        let next = snapshot.draft
        let built = next.clips.isEmpty ? nil : try await Movie.build(next, media: store.media, reusing: movie)
        try Task.checkCancellation()
        if persist { try store.save(next) }
        movie = built
        draft = next
        let item = built?.preview()
        playerStatus = nil
        player.replaceCurrentItem(with: item)
        playerStatus = item?.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in
                guard let self, item === self.player.currentItem else { return }
                self.pause()
                self.problem = item.error?.localizedDescription ?? "Can’t play this clip."
            }
        }
        seek(snapshot.frame)
    }

    private func commit(_ next: Timeline, at target: Int) async throws {
        let previous = Snapshot(draft: draft, frame: frame)
        try await apply(Snapshot(draft: next, frame: target))
        history.append(previous)
        if history.count > 50 { history.removeFirst() }
        future.removeAll()
    }

    func edit(at target: Int? = nil, _ change: (inout Timeline) -> Void) {
        var next = draft
        change(&next)
        guard next != draft else { return }
        let position = target ?? frame
        run("Updating preview") { try await self.commit(next, at: position) }
    }

    func undo(_ redo: Bool = false) {
        guard let snapshot = redo ? future.last : history.last else { return }
        let current = Snapshot(draft: draft, frame: frame)
        run("Updating preview") {
            try await self.apply(snapshot)
            if redo {
                self.future.removeLast()
                self.history.append(current)
            } else {
                self.history.removeLast()
                self.future.append(current)
            }
        }
    }

    func move(by offset: Int) {
        let destination = index + offset
        guard draft.clips.indices.contains(destination) else { return }
        var next = draft
        next.swapNeighbors(index, destination)
        edit(at: next.start(destination)) { $0 = next }
    }

    func saveProject(then replacement: Replacement? = nil) {
        guard projectSave == nil else { return }
        run("Preparing project with videos") {
            let file = try await ProjectFile.prepare(self.draft, media: self.store.media)
            guard !Task.isCancelled else { file.discard(); return }
            self.projectSave = ProjectSave(file: file, next: replacement)
        }
    }

    func replace(with replacement: Replacement) {
        switch replacement {
        case .newEdit:
            newDraft()
        case .project(let url):
            run("Opening project") {
                try self.store.prepare()
                let draft = try await ProjectFile.read(url, into: self.store.media)
                do {
                    try await self.commit(draft, at: 0)
                    self.recoveryFailed = false
                } catch {
                    for name in Set(draft.allClips.map(\.file)) {
                        try? FileManager.default.removeItem(at: self.store.media.appending(path: name))
                    }
                    throw error
                }
            }
        }
    }

    private func newDraft() {
        run("Starting a new edit") {
            try self.store.prepare()
            try await self.commit(Timeline(), at: 0)
            self.recoveryFailed = false
        }
    }

    func addPhotos(_ items: [PhotosPickerItem]) {
        run("Importing videos") {
            var clips: [Clip] = []
            for item in items {
                try Task.checkCancellation()
                guard let file = try await item.loadTransferable(type: PickedMovie.self) else {
                    throw EditError("Can’t read this video. Check that it’s downloaded to your \(UIDevice.current.model).")
                }
                defer { try? FileManager.default.removeItem(at: file.url) }
                clips.append(try await Movie.importClip(from: file.url, into: self.store.media))
            }
            try await self.append(clips)
        }
    }

    func addFiles(_ urls: [URL]) {
        run("Importing videos") {
            var clips: [Clip] = []
            for url in urls {
                try Task.checkCancellation()
                clips.append(try await Movie.importClip(from: url, into: self.store.media))
            }
            try await self.append(clips)
        }
    }

    private func append(_ clips: [Clip]) async throws {
        var next = draft
        next.clips += clips
        try await commit(next, at: draft.duration)
    }

    func sample() {
        run("Preparing the sample") {
            let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".mp4")
            defer { try? FileManager.default.removeItem(at: url) }
            try await Sample.write(to: url)
            let clip = try await Movie.importClip(from: url, into: self.store.media)
            var next = Timeline(clips: [clip])
            next.split(at: Sample.sceneFrames)
            try await self.commit(next, at: 0)
        }
    }

    func export() {
        guard let movie else { return }
        run("Exporting MP4") {
            let url = URL.temporaryDirectory.appending(path: "Cutkind-\(UUID().uuidString.prefix(8)).mp4")
            do {
                try await movie.export(to: url)
                try Task.checkCancellation()
                self.exported = Export(url: url)
            } catch {
                try? FileManager.default.removeItem(at: url)
                throw error
            }
        }
    }
}
