// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import SwiftUI

struct Monitor: UIViewRepresentable {
    @ObservedObject var editor: Editor

    func makeUIView(context: Context) -> Surface { Surface(editor: editor) }
    func updateUIView(_ view: Surface, context: Context) { view.sync() }
}

final class Surface: UIView, UIGestureRecognizerDelegate {
    private final class Viewport: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }

    private struct Gesture {
        let clip: Clip
        let frame: Int
        let sourceSize: CGSize
        var framing: Framing
    }

    private let editor: Editor
    private let pan = UIPanGestureRecognizer()
    private let pinch = UIPinchGestureRecognizer()
    private let viewport = Viewport()
    private var outputSize: CGSize
    private let canvas = UIView()
    private let picture = UIImageView()
    private var loading: Task<Void, Never>?
    private var gesture: Gesture?

    init(editor: Editor) {
        self.editor = editor
        outputSize = editor.draft.canvasSize
        super.init(frame: .zero)
        (viewport.layer as? AVPlayerLayer)?.player = editor.player
        viewport.clipsToBounds = true
        viewport.layer.cornerRadius = 8
        viewport.backgroundColor = .black
        viewport.isUserInteractionEnabled = false
        addSubview(viewport)
        isMultipleTouchEnabled = true
        canvas.backgroundColor = .black
        canvas.isHidden = true
        canvas.addSubview(picture)
        viewport.addSubview(canvas)
        for recognizer in [pan, pinch] {
            recognizer.delegate = self
            recognizer.addTarget(self, action: #selector(handle))
            addGestureRecognizer(recognizer)
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(editor:)") }

    func gestureRecognizer(_ first: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith second: UIGestureRecognizer) -> Bool {
        (first === pan && second === pinch) || (first === pinch && second === pan)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Recognize pinches across the monitor, including the space above and
        // below a wide movie. All framing math stays in picture coordinates.
        viewport.frame = AVMakeRect(aspectRatio: outputSize, insideRect: bounds)
        canvas.frame = viewport.bounds
        updatePicture()
    }

    func sync() {
        if outputSize != editor.draft.canvasSize {
            outputSize = editor.draft.canvasSize
            setNeedsLayout()
        }
        guard loading != nil else { return }
        if let gesture {
            if editor.busy != nil || editor.playing || editor.frame != gesture.frame || editor.selected != gesture.clip {
                clear()
            }
        } else if editor.busy == nil {
            // Keep the last drag position visible while the editor saves the change.
            clear()
        }
    }

    private func begin() {
        guard editor.busy == nil, let clip = editor.selected, let source = editor.selectedSource else { return }
        editor.pause()
        let offset = editor.frame - editor.draft.start(editor.index)
        gesture = Gesture(clip: clip, frame: editor.frame, sourceSize: source.displaySize,
                          framing: clip.framing ?? Framing())
        loading = Task { [weak self] in
            guard let image = try? await source.image(offset: offset), !Task.isCancelled, let self else { return }
            self.picture.image = UIImage(cgImage: image)
            self.canvas.isHidden = false
        }
    }

    private func updatePicture() {
        guard let gesture else { return }
        picture.frame = gesture.framing.rect(source: gesture.sourceSize, canvas: viewport.bounds.size, fill: gesture.clip.fill)
    }

    private func clear() {
        loading?.cancel()
        loading = nil
        gesture = nil
        picture.image = nil
        canvas.isHidden = true
    }

    @objc private func handle(_ sender: UIGestureRecognizer) {
        if sender.state == .cancelled || sender.state == .failed { clear(); return }
        if sender.state == .began && gesture == nil { begin() }
        guard var change = gesture, editor.busy == nil, !editor.playing,
              editor.frame == change.frame, editor.selected == change.clip else { clear(); return }

        if sender === pan {
            change.framing.adjust(source: change.sourceSize, canvas: viewport.bounds.size, fill: change.clip.fill,
                                  translation: pan.translation(in: viewport))
            pan.setTranslation(.zero, in: viewport)
        } else if pinch.numberOfTouches >= 2 {
            change.framing.adjust(source: change.sourceSize, canvas: viewport.bounds.size, fill: change.clip.fill,
                                  scale: pinch.scale, anchor: pinch.location(in: viewport))
            pinch.scale = 1
        }
        gesture = change
        updatePicture()

        // Lifting one finger can end a pinch while a drag is still in progress.
        guard sender.state == .ended,
              ![pan, pinch].contains(where: { $0.state == .began || $0.state == .changed }) else { return }
        guard change.framing != (change.clip.framing ?? Framing()) else { clear(); return }
        gesture = nil
        let index = editor.index
        editor.edit { $0.clips[index].framing = change.framing == Framing() ? nil : change.framing }
    }
}
