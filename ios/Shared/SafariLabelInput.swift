import Foundation
import UniformTypeIdentifiers

enum SafariLabelInput: Sendable {
    enum Media: Sendable {
        case image(Data)
        case pdf(Data)
    }

    enum Kind: String, Sendable {
        case homeboxPreview
        case sharedImage
        case sharedPDF
        case sharedMedia
    }

    struct LabelLine: Decodable, Sendable {
        let text: String
        let italic: Bool
    }

    struct Card: Decodable, Sendable {
        let qrTarget: String
        let lines: [LabelLine]
        let bordered: Bool

    }

    var kind: Kind {
        switch self {
        case .previewImage, .cards: .homeboxPreview
        case .media(let media):
            if media.allSatisfy({ if case .image = $0 { true } else { false } }) {
                .sharedImage
            } else if media.allSatisfy({ if case .pdf = $0 { true } else { false } }) {
                .sharedPDF
            } else {
                .sharedMedia
            }
        }
    }

    var supportsFitToLabel: Bool {
        switch self {
        case .previewImage:
            return true
        case .media(let media):
            return media.contains { item in
                if case .image = item { return true }
                return false
            }
        case .cards:
            return false
        }
    }

    var supportsRearrange: Bool {
        if case .cards = self { return true }
        return supportsFitToLabel
    }

    case media([Media])
    case previewImage(Data)
    case cards([Card])

    static let maximumLabels = 100
    private static let attachmentLimit = 20 * 1024 * 1024

    @MainActor
    static func load(from items: [NSExtensionItem]) async throws -> SafariLabelInput {
        let providers = items.flatMap { $0.attachments ?? [] }
        var previewError: LabelContentError?
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) {
            do {
                if let preview = try await loadPreview(from: provider) {
                    return try preview.makeInput()
                }
            } catch let error as LabelContentError {
                previewError = error
            } catch {
                previewError = .invalidPreview
            }
        }

        let payloads = providers.compactMap { provider -> (NSItemProvider, UTType)? in
            let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
            guard let type = types.first(where: { $0.conforms(to: .pdf) })
                ?? types.first(where: { $0.conforms(to: .image) }) else { return nil }
            return (provider, type)
        }
        guard !payloads.isEmpty else { throw previewError ?? .unsupported }
        guard payloads.count <= maximumLabels else { throw LabelContentError.tooManyLabels }
        var media: [Media] = []
        var remaining = attachmentLimit
        for (provider, type) in payloads {
            guard let data = try? await loadFile(from: provider, type: type, limit: remaining) else {
                throw LabelContentError.invalidAttachment
            }
            remaining -= data.count
            media.append(type.conforms(to: .pdf) ? .pdf(data) : .image(data))
        }
        return .media(media)
    }

    @MainActor
    private static func loadPreview(from provider: NSItemProvider) async throws -> Preview? {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.propertyList.identifier, options: nil) { item, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let properties = item as? [String: Any],
                      let results = properties[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: Any],
                      let payload = results["payload"] as? String else {
                    continuation.resume(returning: nil)
                    return
                }
                guard payload.utf8.count <= 6_100_000 else {
                    continuation.resume(throwing: LabelContentError.invalidPreview)
                    return
                }
                continuation.resume(with: Result {
                    try JSONDecoder().decode(Preview.self, from: Data(payload.utf8))
                })
            }
        }
    }

    @MainActor
    private static func loadFile(from provider: NSItemProvider, type: UTType, limit: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                // The provider may delete this file as soon as the completion handler returns.
                continuation.resume(with: Result {
                    guard let url else { throw LabelContentError.invalidAttachment }
                    let file = try FileHandle(forReadingFrom: url)
                    defer { try? file.close() }
                    guard let data = try file.read(upToCount: limit + 1), !data.isEmpty,
                          data.count <= limit else { throw LabelContentError.invalidAttachment }
                    return data
                })
            }
        }
    }

    private struct Preview: Decodable, Sendable {
        let version: Int
        let status: String
        let png: String?
        let origin: String?
        let cards: [Card]?

        func makeInput() throws -> SafariLabelInput {
            guard version == 1 else { throw LabelContentError.invalidPreview }
            switch status {
            case "image":
                guard let png, let data = Data(base64Encoded: png), !data.isEmpty else {
                    throw LabelContentError.invalidPreview
                }
                return .previewImage(data)
            case "cards":
                return try validatedCards()
            case "openPreview": throw LabelContentError.openPreview
            case "noSelection": throw LabelContentError.noSelection
            case "tooManyLabels": throw LabelContentError.tooManyLabels
            case "unsupported": throw LabelContentError.unsupported
            default: throw LabelContentError.invalidPreview
            }
        }

        private func validatedCards() throws -> SafariLabelInput {
            guard let cards, !cards.isEmpty, let origin,
                  let base = URLComponents(string: origin), Self.validOrigin(base),
                  base.path.isEmpty else { throw LabelContentError.invalidPreview }
            guard cards.count <= SafariLabelInput.maximumLabels else { throw LabelContentError.tooManyLabels }
            guard cards.allSatisfy({ Self.validCard($0, relativeTo: base) }) else {
                throw LabelContentError.invalidPreview
            }
            return .cards(cards)
        }

        private static func validCard(_ card: Card, relativeTo base: URLComponents) -> Bool {
            guard card.qrTarget.utf8.count <= 500, let target = URLComponents(string: card.qrTarget),
                  Self.validOrigin(target), target.scheme == base.scheme, target.host == base.host,
                  target.port == base.port, let assetID = card.lines.first?.text else { return false }
            return assetID.range(of: #"^[0-9]{3}--?[0-9]{3,16}$"#, options: .regularExpression) != nil &&
                target.path.range(of: #"^/a/[0-9]{3}--?[0-9]{3,16}$"#, options: .regularExpression) != nil &&
                target.path.dropFirst(3).filter(\.isNumber) == assetID.filter(\.isNumber) &&
                (1...4).contains(card.lines.count) &&
                card.lines.allSatisfy { !$0.text.isEmpty && $0.text.utf16.count <= 300 }
        }

        private static func validOrigin(_ url: URLComponents) -> Bool {
            ["https", "http"].contains(url.scheme ?? "") && url.host != nil &&
                url.user == nil && url.password == nil && url.query == nil && url.fragment == nil
        }
    }
}

enum LabelContentError: LocalizedError {
    case unsupported
    case openPreview
    case noSelection
    case tooManyLabels
    case invalidPreview
    case invalidAttachment
    case renderingFailed

    var errorDescription: String? {
        switch self {
        case .unsupported: "Share a Homebox label preview, image, or PDF."
        case .openPreview: "Open the Homebox label preview, then share the page."
        case .noSelection: "Select label text in the preview or clear the selection to use the full preview."
        case .tooManyLabels: "Share up to 100 labels at a time."
        case .invalidPreview: "The label preview could not be read. Wait for it to load, then share it again."
        case .invalidAttachment: "The shared image or PDF could not be read."
        case .renderingFailed: "The labels could not be rendered on this stock."
        }
    }
}
