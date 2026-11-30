import PDFKit
import OSLog
import SwiftUI

enum PrintOutcome {
    case submitted
    case cancelled
    case unavailable
    case failed
}

struct LabelPreview: View {
    private static let logger = Logger(subsystem: "com.nerdswhofish.labelprint", category: "share")

    let items: [NSExtensionItem]
    let onCancel: () -> Void
    let onPrint: (Data, LabelStock, @escaping (PrintOutcome) -> Void) -> Void

    @State private var stock: LabelStock = .mm40x30
    @State private var input: SafariLabelInput?
    @State private var preview: PreparedLabel?
    @State private var isLoading = true
    @State private var isPresentingPrint = false
    @State private var errorMessage: String?
    @State private var printError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    previewArea
                    if input != nil {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("Label stock", selection: $stock) {
                                ForEach(LabelStock.allCases, id: \.self) { size in
                                    Text("\(size.widthMM) × \(size.heightMM) mm").tag(size)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.large)
                            .disabled(isPresentingPrint)
                            Text("Match the size of the labels loaded in your printer.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: 460)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Print Label")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                        .disabled(isPresentingPrint)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: printLabel) {
                    Label("Choose Printer", systemImage: "printer")
                        .frame(maxWidth: 420)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("choosePrinter")
                .disabled(preview?.stock != stock || isLoading || isPresentingPrint || errorMessage != nil)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(.bar)
            }
            .alert("Couldn’t open Print Options", isPresented: Binding(
                get: { printError != nil },
                set: { if !$0 { printError = nil } }
            )) {
                Button("OK", role: .cancel) { printError = nil }
            } message: {
                Text(printError ?? "")
            }
        }
        .task(id: stock) { await prepareLabel(stock: stock) }
    }

    @ViewBuilder
    private var previewArea: some View {
        if let preview, preview.stock == stock, !isLoading {
            VStack(alignment: .leading, spacing: 12) {
                Text("Label preview")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("labelPreview")
                if preview.pageCount > 1 {
                    Text("First label shown · \(preview.pageCount) labels ready to print")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Image(uiImage: preview.thumbnail)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 320, maxHeight: 280)
                    .background(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .shadow(color: .black.opacity(0.14), radius: 9, y: 4)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Preview of the label to print")
            }
        } else if let errorMessage {
            ContentUnavailableView("Label unavailable", systemImage: "tag.slash", description: Text(errorMessage))
        } else {
            ProgressView("Preparing label…")
                .frame(maxWidth: .infinity, minHeight: 180)
        }
    }

    @MainActor
    private func prepareLabel(stock: LabelStock) async {
        isLoading = true
        errorMessage = nil
        defer {
            if !Task.isCancelled { isLoading = false }
        }
        do {
            let captured: SafariLabelInput
            if let input {
                captured = input
            } else {
                captured = try await SafariLabelInput.load(from: items)
                try Task.checkCancellation()
                input = captured
                Self.logger.info("Share input received: \(captured.kind.rawValue, privacy: .public)")
            }
            let pdf = try await LabelRenderer.makePDF(from: captured, stock: stock)
            try Task.checkCancellation()
            guard let document = PDFDocument(data: pdf), let page = document.page(at: 0) else {
                Self.logger.error("PDF preview unavailable")
                errorMessage = "Reopen the label in Safari and try again."
                return
            }
            let thumbnail = page.thumbnail(of: CGSize(width: 640, height: 560), for: .mediaBox)
            preview = PreparedLabel(pdf: pdf, thumbnail: thumbnail, stock: stock, pageCount: document.pageCount)
            Self.logger.info("Label PDF ready")
        } catch {
            guard !Task.isCancelled else { return }
            if input == nil {
                Self.logger.error("Share input unsupported or unavailable")
            } else {
                Self.logger.error("Label rendering failed")
            }
            errorMessage = (error as? LabelContentError)?.errorDescription
                ?? "Reopen the label in Safari and try again."
        }
    }

    private func printLabel() {
        guard let preview, preview.stock == stock, !isPresentingPrint else { return }
        isPresentingPrint = true
        onPrint(preview.pdf, preview.stock) { outcome in
            isPresentingPrint = false
            switch outcome {
            case .unavailable:
                Self.logger.error("Native Print Options unavailable")
                printError = "Print Options are unavailable. Close Print Label and try again."
            case .failed:
                Self.logger.error("Native printing failed")
                printError = "Check that your printer is available, then try again."
            case .submitted:
                Self.logger.info("Print job submitted")
            case .cancelled:
                Self.logger.info("Print Options cancelled")
            }
        }
    }

    private struct PreparedLabel {
        let pdf: Data
        let thumbnail: UIImage
        let stock: LabelStock
        let pageCount: Int
    }
}
