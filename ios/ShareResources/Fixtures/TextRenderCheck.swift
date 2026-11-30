import PDFKit
import UIKit

enum TextRenderCheck {
    private typealias CheckFailed = RenderCheck.CheckFailed

    @MainActor
    static func verify(previewDirectory: URL?) async throws {
        let token = String(repeating: "9ZPQ", count: 7)
        let multiline = "Top  shelf\n\(token)\n\nCafé ↑"
        let labels = [("arrow", "↑"), ("short", "rip up"), ("word", "Kitchen"),
                      ("multiline", multiline), ("unicode", "東京 →\nΔ≈✓")]
        for stock in LabelStock.allCases {
            for (name, text) in labels {
                let data = try await TextLabelRenderer.makePDF(text: text, stock: stock)
                let pdf = try RenderCheck.document(data, stock: stock, pages: 1)
                guard let page = pdf.page(at: 0) else { throw CheckFailed.failed }
                let output = RenderCheck.rasterized(page, stock: stock)
                if let directory = previewDirectory {
                    let basename = "\(name)-\(stock.widthMM)x\(stock.heightMM)"
                    try data.write(to: directory.appendingPathComponent("\(basename).pdf"))
                    try output.pngData()?.write(to: directory.appendingPathComponent("\(basename)-203dpi.png"))
                }
                let bounds = try verifyInk(for: output, stock: stock)
                try RenderCheck.check(page.string?.filter { !$0.isWhitespace } == text.filter { !$0.isWhitespace })
                if name == "arrow" {
                    let fillWidth = bounds.width / (stock.printableBounds.width * output.scale)
                    let fillHeight = bounds.height / (stock.printableBounds.height * output.scale)
                    try RenderCheck.check(max(fillWidth, fillHeight) >= 0.9)
                }
                if name == "short" {
                    try RenderCheck.check(bounds.width >= 0.70 * stock.printableBounds.width * output.scale)
                }
                if name == "word" {
                    try RenderCheck.check(page.string == "Kitchen")
                }
                if name == "multiline" {
                    guard let bitmap = output.cgImage, let pixels = RasterLabelFitting.InkBitmap(bitmap) else {
                        throw CheckFailed.failed
                    }
                    let bands = pixels.textBands(in: bounds, mergeGap: 3)
                    try RenderCheck.check(bands.count >= 4)
                    try RenderCheck.check(bands[bands.count - 1].minY - bands[bands.count - 2].maxY > bounds.height / 6)
                }
            }
        }
        try await verifyWhitespace()
        try await verifyRejections()
        print("Typed text rendered on all stocks with exact MediaBoxes, bounded ink and intact characters.")
    }

    private static func verifyInk(for output: UIImage, stock: LabelStock) throws -> CGRect {
        guard let bitmap = output.cgImage, let pixels = RasterLabelFitting.InkBitmap(bitmap),
              let ink = pixels.bounds() else { throw CheckFailed.failed }
        let scale = output.scale
        let stockInk = CGRect(x: ink.minX / scale, y: ink.minY / scale, width: ink.width / scale,
                              height: ink.height / scale)
        try RenderCheck.check(stock.printableBounds.insetBy(dx: -0.5, dy: -0.5).contains(stockInk))
        return ink
    }

    private static func verifyWhitespace() async throws {
        let oneSpace = try await interWordGap("X Y")
        let spaces = try await interWordGap("X    Y")
        let tab = try await interWordGap("X\tY")
        try RenderCheck.check(spaces > oneSpace * 2 && tab > oneSpace * 2)
    }

    private static func interWordGap(_ text: String) async throws -> CGFloat {
        let stock = LabelStock.mm40x30
        let data = try await TextLabelRenderer.makePDF(text: text, stock: stock)
        let pdf = try RenderCheck.document(data, stock: stock, pages: 1)
        guard let page = pdf.page(at: 0), let readback = page.string as NSString?,
              readback.hasPrefix("X"), readback.hasSuffix("Y") else { throw CheckFailed.failed }
        let first = page.characterBounds(at: 0)
        let last = page.characterBounds(at: readback.length - 1)
        return (last.minX - first.maxX) / first.width
    }

    private static func verifyRejections() async throws {
        do {
            _ = try await TextLabelRenderer.makePDF(text: "\t  \n ", stock: .mm40x30)
            throw CheckFailed.failed
        } catch TextLabelError.empty {}
        do {
            let oversized = String(repeating: "↑", count: TextLabelRenderer.maximumInputLength + 1)
            _ = try await TextLabelRenderer.makePDF(text: oversized, stock: .mm40x30)
            throw CheckFailed.failed
        } catch TextLabelError.tooLong {}
        do {
            let dense = String(repeating: "Legible\n", count: 100)
            _ = try await TextLabelRenderer.makePDF(text: dense, stock: .mm40x30)
            throw CheckFailed.failed
        } catch TextLabelError.doesNotFit {}
        do {
            _ = try await TextLabelRenderer.makePDF(text: "X\u{0}Y", stock: .mm40x30)
            throw CheckFailed.failed
        } catch TextLabelError.unsupportedCharacters {}
        let cancelled = Task { try await TextLabelRenderer.makePDF(text: "Kitchen", stock: .mm40x30) }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            throw CheckFailed.failed
        } catch is CancellationError {}
    }
}
