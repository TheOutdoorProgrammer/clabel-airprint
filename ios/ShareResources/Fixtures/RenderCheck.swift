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
            try check(codes(in: rasterized(page, stock: stock)).map(\.messageString) == [target])
            let repaged = try await LabelRenderer.makePDF(from: .media([.pdf(data)]), stock: stock)
            let imported = try document(repaged, stock: stock, pages: 2)
            try check(imported.page(at: 0)?.string?.contains("000-042") == true)
            try check(!SafariLabelInput.media([.pdf(data)]).supportsFitToLabel)
            try check(SafariLabelInput.media([.pdf(data), .image(Data())]).supportsFitToLabel)
            try check(!SafariLabelInput.media([.pdf(data)]).supportsRearrange)
            try await verifyCardStack(input, stock: stock)
        }

        let syntheticImage = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 20)).pngData { context in
            context.cgContext.fill(CGRect(x: 2, y: 2, width: 10, height: 10))
        }
        let imageData = try await LabelRenderer.makePDF(from: .media([.image(syntheticImage)]), stock: .mm40x30)
        _ = try document(imageData, stock: .mm40x30, pages: 1)

        try await verifyRasterFitting()
        let arguments = CommandLine.arguments
        let textPreviewDirectory = arguments.count == 3 && arguments[1] == "--text-previews"
            ? URL(fileURLWithPath: arguments[2], isDirectory: true) : nil
        try await TextRenderCheck.verify(previewDirectory: textPreviewDirectory)
        if arguments.count == 3 && textPreviewDirectory == nil {
            try await verifyPrivateRaster(inputPath: arguments[1], outputPath: arguments[2])
        }
        if arguments.contains("--stress") {
            try await checkLargeRasterBatch()
        }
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

    static func document(_ data: Data, stock: LabelStock, pages: Int) throws -> PDFDocument {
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
    static func rasterized(_ page: PDFPage, stock: LabelStock) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 203 / 72
        format.opaque = true
        let sheet = stock.pageBounds
        let rasterSize = CGSize(width: ceil(sheet.width * format.scale) / format.scale,
                                height: ceil(sheet.height * format.scale) / format.scale)
        return UIGraphicsImageRenderer(size: rasterSize, format: format).image { context in
            context.cgContext.setFillColor(UIColor.white.cgColor)
            context.cgContext.fill(CGRect(origin: .zero, size: rasterSize))
            context.cgContext.translateBy(x: 0, y: stock.pageBounds.height)
            context.cgContext.scaleBy(x: 1, y: -1)
            page.draw(with: .mediaBox, to: context.cgContext)
        }
    }

    private static func codes(in image: UIImage) throws -> [CIQRCodeFeature] {
        guard let bitmap = image.cgImage else { throw CheckFailed.failed }
        let context = CIContext(options: [.useSoftwareRenderer: true])
        guard let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: context, options: [
            CIDetectorAccuracy: CIDetectorAccuracyHigh
        ]) else { throw CheckFailed.failed }
        return detector.features(in: CIImage(cgImage: bitmap)).compactMap { $0 as? CIQRCodeFeature }
    }

    @MainActor
    private static func rasterLabel(
        _ source: Data, stock: LabelStock, fit: Bool, rearrange: Bool = false
    ) async throws -> RenderedLabel {
        let prepared = try await LabelRenderer.preparePDF(
            from: .previewImage(source), stock: stock, fitWhitespace: fit, rearrange: rearrange
        )
        let document = try document(prepared.data, stock: stock, pages: 1)
        guard let page = document.page(at: 0) else { throw CheckFailed.failed }
        let raster = rasterized(page, stock: stock)
        guard let png = raster.pngData() else { throw CheckFailed.failed }
        return RenderedLabel(pdf: prepared.data, png: png, codes: try codes(in: raster),
                             rearranged: prepared.rearrangedPageCount == 1)
    }

    @MainActor
    private static func verifyRasterFitting() async throws {
        let stock = LabelStock.mm40x30
        let sample = try syntheticRaster()
        let original = try await rasterLabel(sample, stock: stock, fit: false)
        let fitted = try await rasterLabel(sample, stock: stock, fit: true)
        try check(original.codes.map(\.messageString) == [target])
        try check(fitted.codes.map(\.messageString) == [target])
        try check((fitted.codes.first?.bounds.width ?? 0) > (original.codes.first?.bounds.width ?? 0) * 1.15)
        for size in LabelStock.allCases {
            try await verifyFourModes(sample, stock: size)
        }
        try await verifyMixedMedia(sample, stock: stock, sourcePDF: original.pdf, expectedPNG: original.png)
        let edge = try syntheticRaster(codeX: 0)
        let fittedEdge = try await rasterLabel(edge, stock: stock, fit: true, rearrange: true)
        try check(fittedEdge.rearranged && fittedEdge.codes.map(\.messageString) == [target])
        let multiple = try syntheticRaster(twoCodes: true)
        let unchanged = try await rasterLabel(multiple, stock: stock, fit: true)
        let declined = try await rasterLabel(multiple, stock: stock, fit: true, rearrange: true)
        try check(!declined.rearranged && declined.png == unchanged.png)
        let angled = try syntheticRaster(codeAngle: .pi / 12)
        let angledResult = try await rasterLabel(angled, stock: stock, fit: false, rearrange: true)
        try check(!angledResult.rearranged && angledResult.codes.map(\.messageString) == [target])

        let blankFormat = UIGraphicsImageRendererFormat()
        blankFormat.scale = 1
        let blankSize = CGSize(width: 100, height: 100)
        let blank = UIGraphicsImageRenderer(size: blankSize, format: blankFormat).pngData { _ in }
        let blankOriginal = try await rasterLabel(blank, stock: stock, fit: false)
        let blankFitted = try await rasterLabel(blank, stock: stock, fit: true)
        try check(blankOriginal.png == blankFitted.png)
        let blankStacked = try await rasterLabel(blank, stock: stock, fit: true, rearrange: true)
        try check(!blankStacked.rearranged && blankStacked.png == blankFitted.png)
        try verifyAsymmetricInk(stock: stock)

        let cancelled = Task { try await LabelRenderer.makePDF(from: .previewImage(sample), stock: stock) }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            throw CheckFailed.failed
        } catch is CancellationError {
            // Cancelled preview work must not return a stale PDF.
        }
    }

    @MainActor
    private static func verifyFourModes(_ sample: Data, stock: LabelStock) async throws {
        for fit in [false, true] {
            for rearrange in [false, true] {
                let label = try await rasterLabel(sample, stock: stock, fit: fit, rearrange: rearrange)
                try check(label.rearranged == rearrange)
                try check(label.codes.map(\.messageString) == [target])
                let measures = try measure(label, stacked: rearrange)
                try check(measures.lines.count == 2 && measures.lines.allSatisfy { $0 > 0 })
            }
        }
    }

    @MainActor
    private static func verifyCardStack(_ input: SafariLabelInput, stock: LabelStock) async throws {
        for fit in [false, true] {
            let stacked = try await LabelRenderer.preparePDF(from: input, stock: stock,
                                                             fitWhitespace: fit, rearrange: true)
            try check(stacked.rearrangedPageCount == 2)
            let pdf = try document(stacked.data, stock: stock, pages: 2)
            guard let page = pdf.page(at: 0) else { throw CheckFailed.failed }
            let text = page.string ?? ""
            for line in ["000-042", "HomeBox", "Sample box", "Supply shelf"] {
                try check(text.contains(line))
            }
            try check(codes(in: rasterized(page, stock: stock)).map(\.messageString) == [target])
        }
    }
}

extension RenderCheck {
    @MainActor
    private static func verifyMixedMedia(
        _ sample: Data, stock: LabelStock, sourcePDF: Data, expectedPNG: Data
    ) async throws {
        let input = SafariLabelInput.media([.pdf(sourcePDF), .image(sample)])
        try check(input.supportsRearrange)
        let stacked = try await LabelRenderer.preparePDF(from: input, stock: stock, rearrange: true)
        try check(stacked.rearrangedPageCount == 1)
        let pdf = try document(stacked.data, stock: stock, pages: 2)
        guard let original = pdf.page(at: 0), let rearranged = pdf.page(at: 1) else { throw CheckFailed.failed }
        let untouched = try await LabelRenderer.makePDF(from: .media([.pdf(sourcePDF)]), stock: stock)
        let referenceDocument = try document(untouched, stock: stock, pages: 1)
        guard let reference = referenceDocument.page(at: 0) else { throw CheckFailed.failed }
        try check(rasterized(original, stock: stock).pngData() == rasterized(reference, stock: stock).pngData())
        try check(rasterized(rearranged, stock: stock).pngData() != expectedPNG)
        try check(codes(in: rasterized(rearranged, stock: stock)).map(\.messageString) == [target])
    }

    @MainActor
    private static func verifyAsymmetricInk(stock: LabelStock) throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300), format: format).image { context in
            context.cgContext.setFillColor(UIColor.black.cgColor)
            context.cgContext.fill(CGRect(x: 120, y: 36, width: 100, height: 10))
            context.cgContext.setFillColor(UIColor(white: 0.96, alpha: 1).cgColor)
            context.cgContext.fill(CGRect(x: 280, y: 80, width: 20, height: 6))
        }
        let bounds = stock.pageBounds
        let printable = bounds.insetBy(dx: 72 / 25.4, dy: 72 / 25.4)
        let qrContext = CIContext(options: [.useSoftwareRenderer: true])
        guard let bitmap = image.cgImage,
              let fitted = RasterLabelFitting.placement(for: bitmap, in: printable, on: bounds, qrContext: qrContext)
        else { throw CheckFailed.failed }
        try check(fitted.image.width == 200 && fitted.image.height == 70)
        try check(try gray(fitted.image, column: 15, row: 15) < 10)
        try check(try (210..<250).contains(gray(fitted.image, column: 175, row: 57)))
    }

    private static func gray(_ image: CGImage, column: Int, row: Int) throws -> UInt8 {
        guard let pixel = image.cropping(to: CGRect(x: column, y: row, width: 1, height: 1)),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else { throw CheckFailed.failed }
        let bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.draw(pixel, in: bounds)
        return data.load(as: UInt8.self)
    }

    @MainActor
    private static func checkLargeRasterBatch() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 1200, height: 1200)
        let image = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            context.cgContext.fill(CGRect(x: 200, y: 200, width: 800, height: 300))
        }
        let input = SafariLabelInput.media(Array(repeating: .image(image), count: 100))
        let measuredStart = ContinuousClock.now
        let pdf = try await LabelRenderer.makePDF(from: input, stock: .mm40x30)
        let duration = measuredStart.duration(to: .now)
        _ = try document(pdf, stock: .mm40x30, pages: 100)
        print("100 × 1200 px raster pages rendered in \(duration).")
    }

    @MainActor
    private static func syntheticRaster(codeX: CGFloat = 27, twoCodes: Bool = false, codeAngle: CGFloat = 0)
        throws -> Data {
        let context = CIContext(options: [.useSoftwareRenderer: true])
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { throw CheckFailed.failed }
        filter.setValue(Data(target.utf8), forKey: "inputMessage")
        guard let code = filter.outputImage, let bitmap = context.createCGImage(code, from: code.extent) else {
            throw CheckFailed.failed
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 526, height: 225)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            context.cgContext.interpolationQuality = .none
            context.cgContext.saveGState()
            context.cgContext.translateBy(x: codeX + 67.5, y: 38 + 67.5)
            context.cgContext.rotate(by: codeAngle)
            UIImage(cgImage: bitmap).draw(in: CGRect(x: -67.5, y: -67.5, width: 135, height: 135))
            context.cgContext.restoreGState()
            if twoCodes {
                UIImage(cgImage: bitmap).draw(in: CGRect(x: 380, y: 35, width: 135, height: 135))
            }
            context.cgContext.setFillColor(UIColor.black.cgColor)
            context.cgContext.fill(CGRect(x: 197, y: 77, width: 124, height: 13))
            context.cgContext.setFillColor(UIColor(white: 0.96, alpha: 1).cgColor)
            context.cgContext.fill(CGRect(x: 197, y: 109, width: 174, height: 9))
        }
    }

    @MainActor
    private static func verifyPrivateRaster(inputPath: String, outputPath: String) async throws {
        let source = try Data(contentsOf: URL(fileURLWithPath: inputPath))
        let directory = URL(fileURLWithPath: outputPath, isDirectory: true)
        let stock = LabelStock.mm40x30
        let modes = [("original", false, false), ("fit", true, false),
                     ("rearrange", false, true), ("rearrange-fit", true, true)]
        let original = try await rasterLabel(source, stock: stock, fit: false)
        try check(original.codes.count == 1)
        for (name, fit, rearrange) in modes {
            let label = try await rasterLabel(source, stock: stock, fit: fit, rearrange: rearrange)
            try check(label.rearranged == rearrange)
            try check(label.codes.map(\.messageString) == original.codes.map(\.messageString))
            let metrics = try measure(label, stacked: rearrange)
            print("\(name) at 203 dpi: QR \(metrics.qr) dots, text line heights \(metrics.lines) dots")
            try label.pdf.write(to: directory.appendingPathComponent("\(name)-40x30.pdf"))
            try label.png.write(to: directory.appendingPathComponent("\(name)-40x30-203dpi.png"))
        }
    }

    private static func measure(_ label: RenderedLabel, stacked: Bool) throws -> (qr: Int, lines: [Int]) {
        guard let code = label.codes.first, let image = UIImage(data: label.png)?.cgImage,
              let pixels = RasterLabelFitting.InkBitmap(image) else { throw CheckFailed.failed }
        let maximumX = ceil(code.bounds.maxX) + 2
        let bottom = ceil(pixels.frame.height - code.bounds.minY) + 2
        let text = stacked
            ? CGRect(x: 0, y: bottom, width: pixels.frame.width, height: pixels.frame.height - bottom)
            : CGRect(x: maximumX, y: 0, width: pixels.frame.width - maximumX, height: pixels.frame.height)
        let lines = pixels.textBands(in: text, mergeGap: 2).map { Int($0.height) }
        return (Int(code.bounds.width.rounded()), lines)
    }

    private struct RenderedLabel {
        let pdf: Data
        let png: Data
        let codes: [CIQRCodeFeature]
        let rearranged: Bool
    }

    static func check(_ succeeded: Bool, file: StaticString = #fileID, line: UInt = #line) throws {
        guard succeeded else {
            FileHandle.standardError.write(Data("Render check failed at \(file):\(line)\n".utf8))
            throw CheckFailed.failed
        }
    }

    enum CheckFailed: Error {
        case failed
    }
}
