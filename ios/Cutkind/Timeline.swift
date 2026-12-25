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
    static let maxVolume = 400
    var volume = 100

    func draggedVolume(dy: CGFloat) -> Int {
        min(Self.maxVolume, max(0, volume - Int((dy * 2).rounded())))
    }
    var fadeIn = 0
    var fadeOut = 0
    var effect = Effect.none
    var amount = 50
}

struct AudioJoin: Codable, Equatable {
    enum Style: String, Codable, CaseIterable {
        case linear, equalPower, smooth, dip, black, white

        var isPicture: Bool { self == .black || self == .white }
        static var audio: [Style] { allCases.filter { !$0.isPicture } }
        // Keep "linear" readable in existing v1/v2 drafts.
        var catalogID: String { self == .linear ? "dissolve" : rawValue }

        var title: String {
            switch self {
            case .black: "Dip to black"
            case .white: "Dip to white"
            case .linear: "Linear"
            case .equalPower: "Equal power"
            case .smooth: "Smooth"
            case .dip: "Dip to silence"
            }
        }

        func gain(_ t: Double) -> Double {
            switch self {
            case .linear, .black, .white: t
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
    var hasAudio: Bool
    var first = 0
    var frames: Int
    var muted = false
    var fill = false
    // Optional so that older drafts still decode.
    var framing: Framing?
    var grade: Grade?
    var sound: ClipSound?
    var incoming: AudioJoin?
    var ramp: SpeedRamp?

    var end: Int { first + frames }
    var overlap: Int { incoming?.frames ?? 0 }

    mutating func splitTail(at offset: Int) -> Clip {
        var tail = self
        tail.id = UUID()
        tail.first += offset
        tail.frames -= offset
        self.frames = offset
        tail.incoming = nil
        tail.sound?.fadeIn = 0
        self.sound?.fadeOut = 0
        tail.clampFades()
        self.clampFades()
        return tail
    }

    mutating func clampFades() {
        guard var s = sound else { return }
        s.fadeIn = min(s.fadeIn, frames)
        s.fadeOut = min(s.fadeOut, frames)
        sound = s == ClipSound() ? nil : s
    }
}

struct AudioItem: Codable, Equatable, Identifiable {
    var id: UUID { clip.id }
    var start: Int
    var lane: Int
    var clip: Clip
    var end: Int { start + clip.frames }
}

struct Timeline: Codable, Equatable {
    static let fps = 30
    static let limit = fps * 60 * 60 * 12
    var version = 1
    var vertical = true
    var clips: [Clip] = [] {
        didSet { version = formatVersion }
    }
    var audio: [AudioItem]? {
        didSet { version = formatVersion }
    }
    var allClips: [Clip] { clips + (audio ?? []).map(\.clip) }

    var graphics: [Graphic]? { didSet { version = formatVersion } }

    private(set) var mixer: Mixer?

    mutating func setMixer(_ value: Mixer) {
        var mix = value
        mix.tracks = mix.tracks.filter { $0.value != TrackMix() }
        mixer = mix == Mixer() ? nil : mix
        version = formatVersion
    }

    private var formatVersion: Int {
        if clips.contains(where: { ($0.sound?.volume ?? 100) > 200 }) ||
            audio?.contains(where: { ($0.clip.sound?.volume ?? 100) > 200 }) == true { return 11 }
        if mixer != nil { return 10 }
        if graphics != nil { return 9 }
        if hasRhythm { return 8 }
        if clips.contains(where: { $0.grade != nil }) { return 5 }
        if clips.contains(where: { ($0.sound?.volume ?? 100) > 100 }) ||
            audio?.contains(where: { ($0.clip.sound?.volume ?? 100) > 100 }) == true { return 4 }
        if audio != nil || clips.contains(where: { $0.incoming?.style.isPicture == true }) { return 3 }
        return captions == nil ? 1 : 2
    }
    private(set) var captions: CaptionTrack?
    var markers: [Int]? { didSet { version = formatVersion } }
    var titles: [Title]? { didSet { version = formatVersion } }
    var adjustments: [AdjustmentLayer]? { didSet { version = formatVersion } }

    mutating func setCaptions(_ track: CaptionTrack) {
        captions = track == CaptionTrack() ? nil : track
        version = formatVersion
    }

    var canvasSize: CGSize {
        vertical ? CGSize(width: 1080, height: 1920) : CGSize(width: 1920, height: 1080)
    }

    // The picture cuts to the incoming clip when its audio starts. Only the
    // outgoing sound continues over that cut, keeping both sources in sync.
    func outgoing(_ i: Int) -> AudioJoin? {
        clips.indices.contains(i + 1) ? clips[i + 1].incoming : nil
    }
    func pictureFrames(_ i: Int) -> Int { clips[i].frames - (outgoing(i)?.frames ?? 0) }
    var duration: Int { max(start(clips.count), audio?.map(\.end).max() ?? 0) }
    func start(_ index: Int) -> Int { clips.indices.prefix(max(0, index)).reduce(0) { $0 + pictureFrames($1) } }

    func joinLimit(_ i: Int, picture: Bool = false) -> Int {
        guard i > 0, i < clips.count,
              picture || (clips[i - 1].hasAudio && clips[i].hasAudio) else { return 0 }
        return max(0, min(clips[i - 1].frames - clips[i - 1].overlap, pictureFrames(i)) - 1)
    }

    func canExtract(_ i: Int) -> Bool {
        clips.indices.contains(i) && clips[i].hasAudio &&
            clips[i].incoming?.style.isPicture != false && outgoing(i)?.style.isPicture != false
    }

    mutating func extractAudio(_ i: Int) {
        guard canExtract(i) else { return }
        var sound = clips[i]
        sound.id = UUID()
        sound.incoming = nil
        sound.framing = nil
        sound.grade = nil
        sound.fill = false
        let at = start(i)
        var items = audio ?? []
        let occupied = Set(items.filter { $0.start < at + sound.frames && at < $0.end }.map(\.lane))
        guard let lane = (0..<256).first(where: { !occupied.contains($0) }) else { return }
        items.append(AudioItem(start: at, lane: lane, clip: sound))
        audio = items
        clips[i].hasAudio = false
        clips[i].muted = false
        clips[i].sound = nil
    }

    func audioNeighbor(_ item: AudioItem, before: Bool) -> AudioItem? {
        audio?.first { other in
            other.lane == item.lane && (before ? other.end == item.start + item.clip.overlap
                : other.start + other.clip.overlap == item.end)
        }
    }

    func audioLimit(_ item: AudioItem) -> Int {
        guard let prior = audioNeighbor(item, before: true) else { return 0 }
        let outgoing = audioNeighbor(item, before: false)?.clip.overlap ?? 0
        return max(0, min(prior.clip.frames - prior.clip.overlap, item.clip.frames - outgoing) - 1)
    }

    mutating func setVolume(_ volume: Int, for id: UUID) {
        func update(_ clip: inout Clip) {
            guard clip.hasAudio else { return }
            var sound = clip.sound ?? ClipSound()
            sound.volume = min(ClipSound.maxVolume, max(0, volume))
            clip.sound = sound == ClipSound() ? nil : sound
        }
        if let i = clips.firstIndex(where: { $0.id == id }) {
            update(&clips[i])
        } else if let i = audio?.firstIndex(where: { $0.id == id }) {
            update(&audio![i].clip)
        }
    }

    mutating func setAudio(_ item: AudioItem, sound: ClipSound?, join: AudioJoin?) {
        guard var items = audio, let index = items.firstIndex(of: item) else { return }
        let shift = item.clip.overlap - (join?.frames ?? 0)
        for i in items.indices where items[i].lane == item.lane && items[i].start >= item.start {
            items[i].start += shift
        }
        items[index].clip.sound = sound
        items[index].clip.incoming = join
        audio = items
    }

    mutating func removeAudio(_ item: AudioItem) {
        guard var items = audio else { return }
        if let next = audioNeighbor(item, before: false), let i = items.firstIndex(of: next) {
            items[i].clip.incoming = nil
        }
        items.removeAll { $0.id == item.id }
        audio = items.isEmpty ? nil : items
    }

    func canSplitAudio(_ item: AudioItem, at frame: Int) -> Bool {
        frame > item.start + item.clip.overlap &&
            frame < item.end - (audioNeighbor(item, before: false)?.clip.overlap ?? 0)
    }

    mutating func splitAudio(_ item: AudioItem, at frame: Int) {
        guard canSplitAudio(item, at: frame), var items = audio,
              let i = items.firstIndex(of: item) else { return }
        let tail = items[i].clip.splitTail(at: frame - item.start)
        items.append(AudioItem(start: frame, lane: item.lane, clip: tail))
        audio = items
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
        let tail = clips[i].splitTail(at: offset)
        clips.insert(tail, at: i + 1)
    }

    func validate() throws {
        var total = 0
        var ids: Set<UUID> = []
        guard version == formatVersion else {
            throw EditError("This draft needs a newer version of Cutkind.")
        }
        try graphics?.validateGraphics()
        try mixer?.validate()
        try captions?.validate()
        try validateRhythm()
        for clip in allClips {
            try clip.ramp?.validate(sourceLength: clip.sourceFrames)
            guard ids.insert(clip.id).inserted, !clip.file.isEmpty,
                  !clip.file.contains("/"), !clip.file.hasPrefix("."),
                  (1...Self.limit).contains(clip.sourceFrames), clip.first >= 0,
                  (1...Self.limit).contains(clip.frames), clip.first <= clip.trimLimit - clip.frames else {
                throw EditError("This draft has an invalid clip.")
            }
            if let grade = clip.grade, !grade.valid { throw EditError("Invalid color grade.") }
            if let framing = clip.framing, !framing.isValid {
                throw EditError("This clip has invalid framing.")
            }
            if let s = clip.sound {
                guard clip.hasAudio, (0...ClipSound.maxVolume).contains(s.volume), (0...100).contains(s.amount),
                      (0...clip.frames).contains(s.fadeIn), (0...clip.frames).contains(s.fadeOut)
                else { throw EditError("This clip has invalid sound settings.") }
            }
        }
        for (i, clip) in clips.enumerated() {
            if let join = clip.incoming {
                guard i > 0, join.style.isPicture || (clip.hasAudio && clips[i - 1].hasAudio), join.frames >= 2,
                      join.frames < clip.frames, join.frames < clips[i - 1].frames - clips[i - 1].overlap
                else { throw EditError("This audio transition is too long for the cut.") }
            }
            total += clip.frames - clip.overlap
            if total > Self.limit { throw EditError("The timeline can’t exceed 12 hours.") }
        }
        if let audio {
            guard !clips.isEmpty else { throw EditError("Remove the extracted audio before deleting the last video.") }
            var last: [Int: AudioItem] = [:]
            for item in audio.sorted(by: { $0.start < $1.start }) {
                let previous = last[item.lane]
                guard (0..<256).contains(item.lane), (0...Self.limit - item.clip.frames).contains(item.start),
                      item.clip.hasAudio, item.clip.grade == nil else { throw EditError("Invalid audio clip.") }
                if let join = item.clip.incoming {
                    guard let previous, !join.style.isPicture, join.frames >= 2, join.frames < item.clip.frames,
                          join.frames < previous.clip.frames - previous.clip.overlap,
                          previous.end == item.start + join.frames else { throw EditError("Invalid audio transition.") }
                } else if let previous, previous.end > item.start {
                    throw EditError("These audio clips overlap.")
                }
                last[item.lane] = item
            }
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
        let used = Set(draft.allClips.map(\.file))
        for name in try FileManager.default.contentsOfDirectory(atPath: media.path)
            where !used.contains(name) && UUID(uuidString: (name as NSString).deletingPathExtension) != nil {
            try FileManager.default.removeItem(at: media.appending(path: name))
        }
    }
}
