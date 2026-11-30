import OSLog
import PDFKit
import SwiftUI

struct LabelMakerView: View {
    let onPrint: (Data, LabelStock, @escaping (PrintOutcome) -> Void) -> Void

    private static let logger = Logger(subsystem: "com.nerdswhofish.labelprint", category: "editor")

    @State private var text = ""
    @State private var stock: LabelStock = .mm40x30
    @State private var renderedLabel: RenderedLabel?
    @State private var renderFailure: RenderFailure?
    @State private var submitted: LabelRequest?
    @State private var isPresentingPrint = false
    @State private var printError: String?
    @State private var showsHelp = false
    @FocusState private var isEditing: Bool
    @ScaledMetric(relativeTo: .body) private var editorHeight = 116

    private var request: LabelRequest {
        LabelRequest(text: text, stock: stock)
    }

    private var currentLabel: RenderedLabel? {
        renderedLabel?.request == request ? renderedLabel : nil
    }

    var body: some View {
        let snapshot = request
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    editor
                    preview
                }
                .frame(maxWidth: 520)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Print Label")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if isEditing {
                        Button("Done") { isEditing = false }
                    } else {
                        Button { showsHelp = true } label: {
                            Label("Print from Safari", systemImage: "questionmark.circle")
                                .labelStyle(.iconOnly)
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { printButton }
            .sheet(isPresented: $showsHelp) { safariHelp }
            .alert("Couldn’t print", isPresented: Binding(
                get: { printError != nil },
                set: { if !$0 { printError = nil } }
            )) {
                Button("OK", role: .cancel) { printError = nil }
            } message: {
                Text(printError ?? "")
            }
        }
        .task(id: snapshot) { await render(snapshot) }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Label text")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            TextEditor(text: $text)
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .focused($isEditing)
                .frame(height: isEditing ? editorHeight * 0.85 : editorHeight)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12)
                )
                .overlay(alignment: .topLeading) {
                    if text.isEmpty && !isEditing {
                        Text("Type a label")
                            .foregroundStyle(.secondary)
                            .padding(13)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .disabled(isPresentingPrint)
                .accessibilityLabel("Label text")
                .accessibilityIdentifier("labelText")
                .privacySensitive()
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Label preview")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Picker("Label stock", selection: $stock) {
                    ForEach(LabelStock.allCases, id: \.self) { size in
                        Text("\(size.widthMM) × \(size.heightMM) mm").tag(size)
                    }
                }
                .pickerStyle(.menu)
                .controlSize(.large)
                .accessibilityIdentifier("typedLabelStock")
                .disabled(isPresentingPrint)
            }
            paper
            if let renderFailure, renderFailure.request == request {
                Text(renderFailure.message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("typedLabelError")
            }
        }
    }

    private var paper: some View {
        let size = stock.pageBounds.size
        let aspectRatio = size.width / size.height
        let previewHeight: CGFloat = isEditing ? 112 : 280
        return Color.white
            .aspectRatio(aspectRatio, contentMode: .fit)
            .frame(maxWidth: min(320, previewHeight * aspectRatio))
            .overlay {
                if let currentLabel {
                    Image(uiImage: currentLabel.thumbnail)
                        .resizable()
                        .accessibilityLabel("Preview of the text label")
                        .accessibilityIdentifier("typedLabelImage")
                        .privacySensitive()
                } else if request.hasText && renderFailure?.request != request {
                    ProgressView().tint(.black).accessibilityLabel("Preparing label")
                } else {
                    Image(systemName: "text.aligncenter")
                        .font(.title2)
                        .foregroundStyle(.black.opacity(0.35))
                        .accessibilityHidden(true)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .shadow(color: .black.opacity(0.14), radius: 9, y: 4)
            .frame(maxWidth: .infinity)
    }

    private var printButton: some View {
        VStack(spacing: 8) {
            if submitted == request {
                Text("Sent to printer")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button(action: printLabel) {
                Label("Print Label", systemImage: "printer")
                    .frame(maxWidth: 420)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityIdentifier("printTypedLabel")
            .disabled(currentLabel == nil || isPresentingPrint)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var safariHelp: some View {
        NavigationStack {
            List {
                Label("Open a label in Homebox", systemImage: "safari")
                Label("Tap Share, then Print Label", systemImage: "square.and.arrow.up")
                Label("Choose your label stock and printer", systemImage: "printer")
                Text("If Print Label is missing, swipe across the share apps and look under More.")
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("Print from Safari")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showsHelp = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @MainActor
    private func render(_ snapshot: LabelRequest) async {
        guard !Task.isCancelled else { return }
        renderedLabel = nil
        renderFailure = nil
        guard snapshot.hasText else { return }

        do {
            try await Task.sleep(for: .milliseconds(125))
            let pdf = try await TextLabelRenderer.makePDF(text: snapshot.text, stock: snapshot.stock)
            try Task.checkCancellation()
            guard let document = PDFDocument(data: pdf), let page = document.page(at: 0) else {
                throw TextLabelError.doesNotFit
            }
            let thumbnail = page.thumbnail(of: CGSize(width: 640, height: 560), for: .mediaBox)
            renderedLabel = RenderedLabel(request: snapshot, pdf: pdf, thumbnail: thumbnail)
            Self.logger.info("Typed label PDF ready")
        } catch {
            guard !Task.isCancelled else { return }
            Self.logger.error("Typed label preview failed")
            let message = (error as? TextLabelError)?.errorDescription ?? "Try shortening the text or changing stock."
            renderFailure = RenderFailure(request: snapshot, message: message)
        }
    }

    private func printLabel() {
        guard let currentLabel, !isPresentingPrint else { return }
        isEditing = false
        isPresentingPrint = true
        submitted = nil
        onPrint(currentLabel.pdf, currentLabel.request.stock) { outcome in
            isPresentingPrint = false
            switch outcome {
            case .submitted:
                Self.logger.info("Typed label job submitted")
                submitted = currentLabel.request
            case .cancelled:
                Self.logger.info("Typed label Print Options cancelled")
            case .unavailable:
                Self.logger.error("Typed label Print Options unavailable")
                printError = "Print Options are unavailable. Try again."
            case .failed:
                Self.logger.error("Typed label print failed")
                printError = "Check that your printer is available, then try again."
            }
        }
    }

    private struct LabelRequest: Equatable {
        let text: String
        let stock: LabelStock

        var hasText: Bool {
            text.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted) != nil
        }
    }

    private struct RenderedLabel {
        let request: LabelRequest
        let pdf: Data
        let thumbnail: UIImage
    }

    private struct RenderFailure {
        let request: LabelRequest
        let message: String
    }
}
