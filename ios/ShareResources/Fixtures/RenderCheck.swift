import CoreImage
import PDFKit
import UIKit
import UniformTypeIdentifiers

@main
struct RenderCheck {
    private static let target = "https://inventory.example.test/a/000--042"

    @MainActor
    static func main() async throws {
        let input = try await SafariLabelInput.load(from: [previewItem(target: target)])
        try check(input.kind == .homeboxPreview)
        for stock in LabelStock.allCases {
            let data = try await LabelRenderer.makePDF(from: input, stock: stock)
            let pdf = try document(data, stock: stock, pages: 2)
            guard let page = pdf.page(at: 0) else { throw CheckFailed.failed }
            try check(page.string?.contains("000-042") == true)
            try check(page.string?.contains("Sample box") == true)
            try verifyQRCode(in: page, stock: stock)
            let repaged = try await LabelRenderer.makePDF(from: .media([.pdf(data)]), stock: stock)
            let imported = try document(repaged, stock: stock, pages: 2)
            try check(imported.page(at: 0)?.string?.contains("000-042") == true)
        }

        let syntheticImage = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 20)).pngData { context in
            context.cgContext.fill(CGRect(x: 2, y: 2, width: 10, height: 10))
        }
        let imageData = try await LabelRenderer.makePDF(from: .media([.image(syntheticImage)]), stock: .mm40x30)
        _ = try document(imageData, stock: .mm40x30, pages: 1)

        do {
            _ = try await SafariLabelInput.load(from: [previewItem(target: "https://other.example.test/a/000-042")])
            throw CheckFailed.failed
        } catch LabelContentError.invalidPreview {
            // The trusted origin comes from the local Safari document.
        }
        print("Native label rendering passed on all stocks, and rendered QR codes decoded at 203 dpi.")
    }

    @MainActor
    private static func previewItem(target: String) -> NSExtensionItem {
        let payload = """
        {
          "version": 1, "status": "cards", "origin": "https://inventory.example.test", "cards": [
            {"qrTarget":"\(target)", "lines":[
              {"text":"000-042","italic":false}, {"text":"HomeBox","italic":true},
              {"text":"Sample box","italic":false}, {"text":"Supply shelf","italic":false}], "bordered":true},
            {"qrTarget":"https://inventory.example.test/a/000-043", "lines":[
              {"text":"000-043","italic":false}, {"text":"Spare parts","italic":false}], "bordered":false}
          ]
        }
        """
        let content = [NSExtensionJavaScriptPreprocessingResultsKey: ["payload": payload]]
        let item = NSExtensionItem()
        item.attachments = [
            NSItemProvider(item: content as NSDictionary, typeIdentifier: UTType.propertyList.identifier)
        ]
        return item
    }

    private static func document(_ data: Data, stock: LabelStock, pages: Int) throws -> PDFDocument {
        guard let pdf = PDFDocument(data: data), pdf.pageCount == pages else { throw CheckFailed.failed }
        for index in 0..<pages {
            guard let page = pdf.page(at: index) else { throw CheckFailed.failed }
            let bounds = page.bounds(for: .mediaBox)
            try check(abs(bounds.width - stock.pageBounds.width) < 0.01)
            try check(abs(bounds.height - stock.pageBounds.height) < 0.01)
        }
        return pdf
    }

    @MainActor
    private static func verifyQRCode(in page: PDFPage, stock: LabelStock) throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 203 / 72
        let image = UIGraphicsImageRenderer(bounds: stock.pageBounds, format: format).image { context in
            context.cgContext.translateBy(x: 0, y: stock.pageBounds.height)
            context.cgContext.scaleBy(x: 1, y: -1)
            page.draw(with: .mediaBox, to: context.cgContext)
        }
        guard let bitmap = image.cgImage else { throw CheckFailed.failed }
        let context = CIContext(options: [.useSoftwareRenderer: true])
        guard let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: context, options: [
            CIDetectorAccuracy: CIDetectorAccuracyHigh
        ]) else { throw CheckFailed.failed }
        let matches = detector.features(in: CIImage(cgImage: bitmap)).compactMap {
            ($0 as? CIQRCodeFeature)?.messageString
        }
        try check(matches == [target])
    }

    private static func check(_ succeeded: Bool, line: UInt = #line) throws {
        guard succeeded else {
            print("Render check failed at line \(line)")
            throw CheckFailed.failed
        }
    }

    private enum CheckFailed: Error {
        case failed
    }
}
