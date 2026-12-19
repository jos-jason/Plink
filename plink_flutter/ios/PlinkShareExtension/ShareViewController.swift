//
//  ShareViewController.swift
//  PlinkShareExtension
//
//  "Save to Plink" from any app's share sheet. The Flutter app keeps a
//  snapshot of its boards in the shared App Group container; this extension
//  shows them, and saves each shared link as a small JSON file in an inbox
//  folder there. The app imports the inbox when it opens or comes back to
//  the foreground (lib/data/share_inbox.dart).
//

import ImageIO
import LinkPresentation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private let appGroup = "group.Babymechanical.Plink"
private let plinkAmber = Color(red: 0.847, green: 0.541, blue: 0.102)

/// Where the app and this extension exchange files.
enum ShareStore {
    static var folder: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("share", isDirectory: true)
    }

    static func loadBoards() -> [BoardInfo] {
        guard let url = folder?.appendingPathComponent("boards.json"),
              let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(BoardSnapshot.self, from: data)
        else { return [] }
        return snapshot.boards
    }

    /// Writes one inbox file per share, so saves never overwrite each other
    /// or race with the app's import.
    static func save(_ item: SharedItem, picture: Data?) throws {
        guard let inbox = folder?.appendingPathComponent("inbox", isDirectory: true) else {
            throw CocoaError(.fileNoSuchFile)
        }
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        // The picture first: the app acts on the JSON as soon as it appears.
        let name = UUID().uuidString
        try? picture?.write(to: inbox.appendingPathComponent("\(name).jpg"), options: .atomic)
        let data = try JSONEncoder().encode(item)
        try data.write(to: inbox.appendingPathComponent("\(name).json"), options: .atomic)
    }
}

struct BoardSnapshot: Decodable {
    let boards: [BoardInfo]
}

struct BoardInfo: Decodable, Identifiable {
    let id: String
    let name: String
    /// An SF Symbol name chosen by the app to match the board's icon.
    let symbol: String
}

struct SharedItem: Encodable {
    let url: String
    let title: String
    let boardIds: [String]
    let sharedAt: Int64
}

/// Suggests boards from how the library is already filed. The app learns the
/// votes (lib/services/board_suggester.dart) and writes them to
/// share/suggest.json; `words` must split text the way its `wordsFor` does.
struct BoardSuggester {
    private let votes: [String: [String: Double]]

    static func load() -> BoardSuggester {
        guard let url = ShareStore.folder?.appendingPathComponent("suggest.json"),
              let data = try? Data(contentsOf: url),
              let votes = try? JSONDecoder().decode([String: [String: Double]].self, from: data)
        else { return BoardSuggester(votes: [:]) }
        return BoardSuggester(votes: votes)
    }

    func suggest(url: URL, title: String, max: Int = 4) -> [String] {
        var scores: [String: Double] = [:]
        for word in Self.words(url: url, title: title) {
            for (id, vote) in votes[word] ?? [:] { scores[id, default: 0] += vote }
        }
        return scores.filter { $0.value >= 0.12 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(max).map(\.key)
    }

    static func words(url: URL, title: String) -> Set<String> {
        let known = !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let text = (known ? title : url.path)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
            .lowercased()
        var words = Set<String>()
        for part in text.split(whereSeparator: { !$0.isASCII || !($0.isLetter || $0.isNumber) }) {
            var word = String(part)
            if word.count < 2 || word.allSatisfy(\.isNumber) { continue }
            if word.count > 4, word.hasSuffix("s"), !word.hasSuffix("ss") { word.removeLast() }
            words.insert(word)
        }
        if let host = url.host(percentEncoded: false)?.lowercased() {
            words.insert("@" + (host.hasPrefix("www.") ? String(host.dropFirst(4)) : host))
        }
        return words
    }
}

// MARK: - View Controller

@objc(ShareViewController)
class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()

        let attachments = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }

        let viewModel = SharePreviewViewModel()
        let shareView = ShareExtensionView(
            viewModel: viewModel,
            onSave: { [weak self] in self?.save(viewModel) },
            onCancel: { [weak self] in
                self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
            }
        )
        .tint(plinkAmber)

        let host = UIHostingController(rootView: shareView)
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        host.didMove(toParent: self)

        Task { @MainActor in
            viewModel.boards = ShareStore.loadBoards()
            viewModel.suggester = BoardSuggester.load()
            for provider in attachments {
                if let url = await Self.extractURL(from: provider) {
                    viewModel.setURL(url)
                    break
                }
            }
            if viewModel.url == nil { viewModel.isLoading = false }
        }
    }

    private func save(_ viewModel: SharePreviewViewModel) {
        guard let url = viewModel.url else { return }
        do {
            try ShareStore.save(SharedItem(
                url: url.absoluteString,
                title: viewModel.title,
                boardIds: Array(viewModel.selectedBoardIDs),
                sharedAt: Int64(Date().timeIntervalSince1970 * 1000)
            ), picture: viewModel.pictureData)
            extensionContext?.completeRequest(returningItems: nil)
        } catch {
            viewModel.saveError = "Couldn’t save to Plink. Open Plink once, then try again."
        }
    }

    /// The first web link in a shared item: a URL, or text containing one
    /// (Instagram, TikTok and others share "Check this out https://…").
    static func extractURL(from provider: NSItemProvider) async -> URL? {
        for type in [UTType.url.identifier, UTType.plainText.identifier] {
            guard provider.hasItemConformingToTypeIdentifier(type) else { continue }
            guard let item = try? await provider.loadItem(forTypeIdentifier: type) else { continue }
            if let url = item as? URL, url.scheme?.hasPrefix("http") == true { return url }
            if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil),
               url.scheme?.hasPrefix("http") == true { return url }
            if let text = item as? String, let url = firstLink(in: text) { return url }
        }
        return nil
    }

    static func firstLink(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        return detector?.matches(in: text, range: range)
            .compactMap(\.url)
            .first { $0.scheme?.hasPrefix("http") == true }
    }
}

// MARK: - View Model

@MainActor
@Observable
final class SharePreviewViewModel {
    var url: URL?
    var domain = ""
    var title = ""
    var previewImage: UIImage?
    var isLoading = true
    var isFetchingPreview = false
    var boards: [BoardInfo] = []
    var selectedBoardIDs: Set<String> = []
    var saveError: String?
    var suggester: BoardSuggester?
    private var suggestedIDs: [String] = []

    /// The page's picture (not its icon), to save along with the link.
    private(set) var pictureData: Data?

    var suggestedBoards: [BoardInfo] {
        suggestedIDs.compactMap { id in boards.first { $0.id == id } }
    }

    private func updateSuggestions() {
        // Once a board is picked the tiles stay put, so none moves as the
        // title arrives.
        guard let url, selectedBoardIDs.isEmpty else { return }
        suggestedIDs = suggester?.suggest(url: url, title: title) ?? []
    }

    func setURL(_ url: URL) {
        self.url = url
        domain = url.host(percentEncoded: false)?.replacingOccurrences(of: "www.", with: "") ?? ""
        isLoading = false
        isFetchingPreview = true
        updateSuggestions()
        Task {
            if let metadata = try? await LPMetadataProvider().startFetchingMetadata(for: url) {
                title = metadata.title ?? ""
                updateSuggestions()
                if let data = await Self.loadData(from: metadata.imageProvider),
                   let image = UIImage(data: data) {
                    previewImage = image
                    pictureData = Self.jpeg(data)
                } else if let data = await Self.loadData(from: metadata.iconProvider) {
                    previewImage = UIImage(data: data)
                }
            }
            isFetchingPreview = false
        }
    }

    private static func loadData(from provider: NSItemProvider?) async -> Data? {
        guard let provider else { return nil }
        return await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    /// A JPEG at most 1200 pixels a side: small, and readable by the app
    /// whatever format the site used.
    private static func jpeg(_ data: Data) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1200,
        ]
        let out = NSMutableData()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let target = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(target) ? out as Data : nil
    }
}

// MARK: - View

struct ShareExtensionView: View {
    @Bindable var viewModel: SharePreviewViewModel
    let onSave: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Save to Plink")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: onCancel)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: onSave)
                            .fontWeight(.semibold)
                            .disabled(viewModel.url == nil)
                    }
                }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: 16) {
                if viewModel.url != nil {
                    linkCard
                } else if viewModel.isLoading {
                    ProgressView("Loading link…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                } else {
                    ContentUnavailableView(
                        "No Link Found",
                        systemImage: "link.badge.plus",
                        description: Text("Plink saves web links. This item doesn’t contain one.")
                    )
                }

                if let error = viewModel.saveError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal)
                }

                if !viewModel.boards.isEmpty {
                    boardGrid
                }
            }
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
    }

    private var linkCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let image = viewModel.previewImage {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity, maxHeight: 180)
                    .clipped()
            } else if viewModel.isFetchingPreview {
                Rectangle()
                    .fill(.quaternary)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .overlay { ProgressView() }
            }
            VStack(alignment: .leading, spacing: 4) {
                if !viewModel.title.isEmpty {
                    Text(viewModel.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                }
                Label(viewModel.domain, systemImage: "link")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.1), radius: 6, y: 3)
        .padding(.horizontal)
    }

    private var boardGrid: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !viewModel.suggestedBoards.isEmpty {
                boardSection("Suggested", viewModel.suggestedBoards)
            }
            boardSection(viewModel.suggestedBoards.isEmpty ? "Save to Board" : "All Boards", viewModel.boards)
        }
    }

    private func boardSection(_ heading: String, _ boards: [BoardInfo]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(heading)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 10)], spacing: 10) {
                ForEach(boards) { board in
                    let selected = viewModel.selectedBoardIDs.contains(board.id)
                    Button {
                        if selected {
                            viewModel.selectedBoardIDs.remove(board.id)
                        } else {
                            viewModel.selectedBoardIDs.insert(board.id)
                        }
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: UIImage(systemName: board.symbol) != nil ? board.symbol : "folder")
                                .font(.title2)
                                .frame(height: 28)
                            Text(board.name)
                                .font(.caption)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity, minHeight: 72)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 10)
                        .background(selected ? plinkAmber.opacity(0.15) : Color.secondary.opacity(0.1))
                        .foregroundStyle(selected ? plinkAmber : .primary)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(selected ? plinkAmber : .clear, lineWidth: 2)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
        }
    }
}
