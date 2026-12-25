// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

struct EditError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct ClipSound: Codable, Equatable {
    enum Effect: String, Codable, CaseIterable {
        case none, echo, slapback, room, tremolo
    }
    var volume = 100
    var fadeIn = 0
    var fadeOut = 0
    var effect = Effect.none
    var amount = 50
}

struct AudioJoin: Codable, Equatable {
    enum Style: String, Codable, CaseIterable {
        case linear, equalPower, smooth, dip

        var title: String {
            switch self {
            case .linear: "Linear"
            case .equalPower: "Equal power"
            case .smooth: "Smooth"
            case .dip: "Dip to silence"
            }
        }

        func gain(_ t: Double) -> Double {
            switch self {
            case .linear: t
            case .equalPower: sin(t * .pi / 2)
            case .smooth: t * t * (3 - 2 * t)
            case .dip: max(0, 2 * t - 1)
            }
        }
    }
    var style: Style
    var frames: Int
}

struct Framing: Codable, Equatable {
    static let zoomRange: ClosedRange<CGFloat> = 0.25...8
    var zoom: CGFloat = 1
    // Fractions of the larger of the canvas and the displayed picture on each
    // axis. This lets even very tall Fill crops reach both ends of the source.
    var x: CGFloat = 0
    var y: CGFloat = 0

    var isValid: Bool {
        Self.zoomRange.contains(zoom) && abs(x) <= 0.5 && abs(y) <= 0.5
    }

    func rect(source: CGSize, canvas: CGSize, fill: Bool) -> CGRect {
        let sx = canvas.width / source.width
        let sy = canvas.height / source.height
        let scale = (fill ? max(sx, sy) : min(sx, sy)) * zoom
        let width = source.width * scale, height = source.height * scale
        return CGRect(x: (canvas.width - width) / 2 + x * max(canvas.width, width),
                      y: (canvas.height - height) / 2 + y * max(canvas.height, height),
                      width: width, height: height)
    }

    mutating func adjust(source: CGSize, canvas: CGSize, fill: Bool, translation: CGPoint = .zero,
                         scale: CGFloat = 1, anchor: CGPoint = .zero) {
        guard canvas.width > 0, canvas.height > 0, scale.isFinite, scale > 0 else { return }
        let old = rect(source: source, canvas: canvas, fill: fill)
        let next = min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, zoom * scale))
        let ratio = next / zoom
        // Scale around the fingers, keeping part of the picture within reach.
        func offset(_ center: CGFloat, _ pivot: CGFloat, _ delta: CGFloat, _ length: CGFloat, _ limit: CGFloat) -> CGFloat {
            let moved = pivot + (center - pivot) * ratio + delta
            return min(0.5, max(-0.5, (moved - limit / 2) / max(limit, length * ratio)))
        }
        x = offset(old.midX, anchor.x, translation.x, old.width, canvas.width)
        y = offset(old.midY, anchor.y, translation.y, old.height, canvas.height)
        zoom = next
    }
}

struct Clip: Codable, Identifiable, Equatable {
    var id = UUID()
    var file: String
    let sourceFrames: Int
    let hasAudio: Bool
    var first = 0
    var frames: Int
    var muted = false
    var fill = false
    // Optional so that older drafts still decode.
    var framing: Framing?
    var sound: ClipSound?
    var incoming: AudioJoin?

    var end: Int { first + frames }
    var overlap: Int { incoming?.frames ?? 0 }

    mutating func clampFades() {
        guard var s = sound else { return }
        s.fadeIn = min(s.fadeIn, frames)
        s.fadeOut = min(s.fadeOut, frames)
        sound = s == ClipSound() ? nil : s
    }
}

struct Timeline: Codable, Equatable {
    static let fps = 30
    static let limit = fps * 60 * 60 * 12
    var version = 1
    var vertical = true
    var clips: [Clip] = []

    var canvasSize: CGSize {
        vertical ? CGSize(width: 1080, height: 1920) : CGSize(width: 1920, height: 1080)
    }

    // The picture cuts to the incoming clip when its audio starts. Only the
    // outgoing sound continues over that cut, keeping both sources in sync.
    func outgoing(_ i: Int) -> AudioJoin? {
        clips.indices.contains(i + 1) ? clips[i + 1].incoming : nil
    }
    func pictureFrames(_ i: Int) -> Int { clips[i].frames - (outgoing(i)?.frames ?? 0) }
    var duration: Int { start(clips.count) }
    func start(_ index: Int) -> Int { clips.indices.prefix(max(0, index)).reduce(0) { $0 + pictureFrames($1) } }

    func joinLimit(_ i: Int) -> Int {
        guard i > 0, i < clips.count, clips[i - 1].hasAudio, clips[i].hasAudio else { return 0 }
        return max(0, min(clips[i - 1].frames - clips[i - 1].overlap, pictureFrames(i)) - 1)
    }

    mutating func trim(_ i: Int, to clip: Clip) {
        clips[i] = clip
        clips[i].clampFades()
        var available = clip.frames - 1
        for j in i...(i + 1) where j < clips.count {
            if let join = clips[j].incoming {
                let length = min(available, join.frames)
                clips[j].incoming = length >= 2 ? AudioJoin(style: join.style, frames: length) : nil
                available -= clips[j].overlap
            }
        }
    }

    mutating func remove(_ i: Int) {
        clips.remove(at: i)
        if i < clips.count { clips[i].incoming = nil }
    }

    mutating func swapNeighbors(_ a: Int, _ b: Int) {
        clips.swapAt(a, b)
        for i in min(a, b)...(max(a, b) + 1) where i < clips.count { clips[i].incoming = nil }
    }

    func index(at frame: Int) -> Int {
        var remaining = frame
        for index in clips.indices {
            let length = pictureFrames(index)
            if remaining < length { return index }
            remaining -= length
        }
        return max(0, clips.count - 1)
    }

    static func timecode(_ frame: Int) -> String {
        let seconds = frame / fps
        return String(format: "%02d:%02d.%02d", seconds / 60, seconds % 60, frame % fps)
    }

    mutating func split(at frame: Int) {
        let i = index(at: frame)
        let offset = frame - start(i)
        guard clips.indices.contains(i), offset > clips[i].overlap, offset < pictureFrames(i) else { return }
        var tail = clips[i]
        tail.id = UUID()
        tail.first += offset
        tail.frames -= offset
        clips[i].frames = offset
        tail.incoming = nil
        tail.sound?.fadeIn = 0
        clips[i].sound?.fadeOut = 0
        tail.clampFades()
        clips[i].clampFades()
        clips.insert(tail, at: i + 1)
    }

    func validate() throws {
        var total = 0
        var ids: Set<UUID> = []
        guard version == 1 else { throw EditError("This draft needs a newer version of Cutkind.") }
        for (i, clip) in clips.enumerated() {
            guard ids.insert(clip.id).inserted, !clip.file.isEmpty,
                  !clip.file.contains("/"), !clip.file.hasPrefix("."),
                  (1...Self.limit).contains(clip.sourceFrames), clip.first >= 0,
                  clip.first < clip.sourceFrames, (1...clip.sourceFrames).contains(clip.frames),
                  clip.end <= clip.sourceFrames else {
                throw EditError("This draft has an invalid clip.")
            }
            if let framing = clip.framing, !framing.isValid {
                throw EditError("This clip has invalid framing.")
            }
            if let s = clip.sound {
                guard clip.hasAudio, (0...100).contains(s.volume), (0...100).contains(s.amount),
                      (0...clip.frames).contains(s.fadeIn), (0...clip.frames).contains(s.fadeOut)
                else { throw EditError("This clip has invalid sound settings.") }
            }
            if let join = clip.incoming {
                guard i > 0, clip.hasAudio, clips[i - 1].hasAudio, join.frames >= 2,
                      join.frames < clip.frames, join.frames < clips[i - 1].frames - clips[i - 1].overlap
                else { throw EditError("This audio transition is too long for the cut.") }
            }
            total += clip.frames - clip.overlap
            if total > Self.limit { throw EditError("The timeline can’t exceed 12 hours.") }
        }
    }
}

struct DraftStore {
    let root: URL
    var media: URL { root.appending(path: "Media", directoryHint: .isDirectory) }
    private var file: URL { root.appending(path: "Draft.json") }

    func prepare() throws {
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
    }

    func read() throws -> Timeline {
        guard FileManager.default.fileExists(atPath: file.path) else { return Timeline() }
        let draft = try JSONDecoder().decode(Timeline.self, from: Data(contentsOf: file))
        try draft.validate()
        return draft
    }

    func save(_ draft: Timeline) throws {
        try draft.validate()
        try JSONEncoder().encode(draft).write(to: file, options: .atomic)
    }

    // Undo history lives for the current session. Only collect private imports on next launch.
    func collectUnusedMedia(keeping draft: Timeline) throws {
        let used = Set(draft.clips.map(\.file))
        for name in try FileManager.default.contentsOfDirectory(atPath: media.path)
            where !used.contains(name) && UUID(uuidString: (name as NSString).deletingPathExtension) != nil {
            try FileManager.default.removeItem(at: media.appending(path: name))
        }
    }
}
