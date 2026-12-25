// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import UniformTypeIdentifiers

extension UTType {
    static let cutkindProject = UTType(exportedAs: "org.cutkind.ios-project", conformingTo: .data)
}

// A length-prefixed timeline followed by one length-prefixed video per distinct
// source, in first-use order. Stream the videos so memory is independent of duration.
struct ProjectFile {
    let url: URL

    private init(url: URL) { self.url = url }

    private static let header = Data("Cutkind iOS 1\n".utf8)
    private static let maxTimelineBytes = 16 * 1024 * 1024
    private static let invalid = EditError("This Cutkind project is incomplete or damaged.")

    static func prepare(_ draft: Timeline, media: URL) async throws -> ProjectFile {
        try draft.validate()
        guard !draft.clips.isEmpty else { throw EditError("Add a video before saving a project.") }
        let json = try JSONEncoder().encode(draft)
        guard json.count <= maxTimelineBytes else { throw EditError("This timeline is too large to save.") }

        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let project = ProjectFile(url: folder.appending(path: "Cutkind Project.cutkindios"))
        do {
            try header.write(to: project.url)
            let output = try FileHandle(forWritingTo: project.url)
            defer { try? output.close() }
            try output.seekToEnd()
            try writeSize(UInt64(json.count), to: output)
            try output.write(contentsOf: json)
            var stored = Set<String>()
            for clip in draft.allClips where stored.insert(clip.file).inserted {
                let input = try FileHandle(forReadingFrom: media.appending(path: clip.file))
                defer { try? input.close() }
                let size = try input.seekToEnd()
                guard size > 0 else { throw EditError("A source video is empty.") }
                try input.seek(toOffset: 0)
                try writeSize(size, to: output)
                try copy(size, from: input, to: output)
            }
            try output.synchronize()
            try Task.checkCancellation()
            return project
        } catch {
            project.discard()
            throw error
        }
    }

    func discard() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    static func read(_ url: URL, into media: URL) async throws -> Timeline {
        guard url.isFileURL else { throw invalid }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var error: NSError?
        var result: Result<Timeline, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { source in
            result = Result { try unpack(source, into: media) }
        }
        if let error { throw error }
        guard let result else { throw invalid }
        return try result.get()
    }

    private static func unpack(_ url: URL, into media: URL) throws -> Timeline {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        guard try input.read(upToCount: header.count) == header else {
            throw EditError("Choose a project saved by Cutkind on iPhone or iPad.")
        }
        let length = try readSize(from: input)
        guard length <= maxTimelineBytes,
              let json = try input.read(upToCount: Int(length)), json.count == length,
              var draft = try? JSONDecoder().decode(Timeline.self, from: json),
              !draft.clips.isEmpty else { throw invalid }
        try draft.validate()

        // Never use an archive name as a destination. Existing drafts and undo
        // entries can still refer to the original media, even on the same device.
        var imported: [String: String] = [:]
        do {
            for clip in draft.allClips where imported[clip.file] == nil {
                let source = clip.file
                let size = try readSize(from: input)
                let ext = (source as NSString).pathExtension
                let name = UUID().uuidString + (ext.isEmpty ? "" : "." + ext)
                let target = media.appending(path: name)
                try Data().write(to: target, options: .withoutOverwriting)
                imported[source] = name
                let output = try FileHandle(forWritingTo: target)
                defer { try? output.close() }
                try copy(size, from: input, to: output)
            }
            for index in draft.clips.indices {
                draft.clips[index].file = imported[draft.clips[index].file]!
            }
            if var items = draft.audio {
                for index in items.indices { items[index].clip.file = imported[items[index].clip.file]! }
                draft.audio = items
            }
            guard try input.read(upToCount: 1) == nil else { throw invalid }
            return draft
        } catch {
            for name in imported.values { try? FileManager.default.removeItem(at: media.appending(path: name)) }
            throw error
        }
    }

    private static func writeSize(_ size: UInt64, to file: FileHandle) throws {
        try withUnsafeBytes(of: size.bigEndian) { try file.write(contentsOf: $0) }
    }

    private static func readSize(from file: FileHandle) throws -> UInt64 {
        guard let bytes = try file.read(upToCount: 8), bytes.count == 8 else { throw invalid }
        let size = bytes.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self).bigEndian }
        guard size > 0 else { throw invalid }
        return size
    }

    private static func copy(_ size: UInt64, from input: FileHandle, to output: FileHandle) throws {
        var remaining = size
        while remaining > 0 {
            try Task.checkCancellation()
            try autoreleasepool {
                let count = Int(min(remaining, 1024 * 1024))
                guard let bytes = try input.read(upToCount: count), !bytes.isEmpty else { throw invalid }
                try output.write(contentsOf: bytes)
                remaining -= UInt64(bytes.count)
            }
        }
    }
}
