// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

struct HelpTopic: Decodable, Identifiable {
    let id: String
    let title: String
    let caption: String
    private let image: [String: String]
    private let steps: [[String: String]]

    private func local(_ text: [String: String]) -> String? {
        text["ios"] ?? text["mobile"] ?? text["all"]
    }

    var instructions: [String] { steps.compactMap(local) }

    var screenshot: UIImage? {
        guard let name = local(image),
              let path = Bundle.main.path(forResource: name, ofType: "png", inDirectory: "ios") else { return nil }
        return UIImage(contentsOfFile: path)
    }

    static let topics: [HelpTopic] = {
        guard let url = Bundle.main.url(forResource: "guide", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let topics = try? JSONDecoder().decode([HelpTopic].self, from: data) else { return [] }
        return topics
    }()

    func matches(_ query: String) -> Bool {
        query.isEmpty || ([title, caption] + instructions).contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

struct HelpGuide: View {
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        let topics = HelpTopic.topics.filter { $0.matches(search.trimmingCharacters(in: .whitespaces)) }
        NavigationStack {
            List(topics) { topic in
                NavigationLink {
                    HelpArticle(topic: topic)
                } label: {
                    Text(topic.title).padding(.vertical, 8)
                }
                .accessibilityIdentifier("help-" + topic.id)
                .listRowBackground(Ink.panel)
            }
            .scrollContentBackground(.hidden)
            .background(Ink.canvas)
            .overlay {
                if HelpTopic.topics.isEmpty {
                    ContentUnavailableView("Guide unavailable", systemImage: "book.closed")
                } else if topics.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .navigationTitle("Cutkind Help")
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search topics and steps")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(Ink.rose)
        .presentationDetents([.large])
    }
}

private struct HelpArticle: View {
    let topic: HelpTopic
    @State private var enlarged = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(topic.title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                ForEach(Array(topic.instructions.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1)").font(.headline.monospacedDigit()).foregroundStyle(Ink.rose)
                        Text(step).lineSpacing(3)
                    }
                    .accessibilityElement(children: .combine)
                }
                if let shot = topic.screenshot {
                    Divider()
                    Text(topic.caption).foregroundStyle(Ink.soft)
                    Button { enlarged = true } label: {
                        VStack(spacing: 12) {
                            Image(uiImage: shot).resizable().scaledToFit().frame(maxHeight: 350)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            Label("Enlarge screenshot", systemImage: "plus.magnifyingglass")
                        }.frame(maxWidth: .infinity)
                    }
                    .accessibilityLabel("Enlarge screenshot")
                    .fullScreenCover(isPresented: $enlarged) {
                        NavigationStack {
                            ZoomableScreenshot(image: shot)
                                .background(Color.black)
                                .navigationTitle("Screenshot")
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar {
                                    ToolbarItem(placement: .confirmationAction) {
                                        Button("Done") { enlarged = false }
                                    }
                                }
                        }
                    }
                }
            }
            .padding(22).frame(maxWidth: 650, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
        .background(Ink.canvas)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// Let UIKit handle pinch, pan and changes to the available area on iPad.
private struct ZoomableScreenshot: UIViewRepresentable {
    let image: UIImage

    final class ZoomView: UIScrollView, UIScrollViewDelegate {
        let picture = UIImageView()
        private var lastSize = CGSize.zero

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.size != lastSize else { return }
            lastSize = bounds.size
            zoomScale = 1
            picture.frame = bounds
            contentSize = bounds.size
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
    }

    func makeUIView(context: Context) -> ZoomView {
        let scroll = ZoomView()
        scroll.delegate = scroll
        scroll.maximumZoomScale = 5
        scroll.picture.image = image
        scroll.picture.contentMode = .scaleAspectFit
        scroll.addSubview(scroll.picture)
        return scroll
    }

    func updateUIView(_ uiView: ZoomView, context: Context) {}
}
