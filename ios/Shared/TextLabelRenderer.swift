import CoreText
import UIKit

enum TextLabelError: LocalizedError {
    case empty
    case tooLong
    case doesNotFit
    case unsupportedCharacters

    var errorDescription: String? {
        switch self {
        case .empty: "Enter text for the label."
        case .tooLong: "This text is too long for a label. Shorten it and try again."
        case .doesNotFit: "This text does not fit legibly. Shorten it or choose a larger label."
        case .unsupportedCharacters: "Remove nonprinting control characters from the label."
        }
    }
}

enum TextLabelRenderer {
    static let maximumInputLength = 1_000
    private static let maximumUTF16Length = 8_000
    private static let minimumFontSize: CGFloat = 6
    private static let preferredUnwrappedFontSize: CGFloat = 18

    private struct Row {
        let line: CTLine
        let baseline: CGFloat
        let left: CGFloat
        let right: CGFloat
    }

    private struct Layout {
        let rows: [Row]
        let ink: CGRect
        let hasGlyphInk: Bool
    }

    static func makePDF(text: String, stock: LabelStock) async throws -> Data {
        let worker = Task.detached(priority: .userInitiated) {
            try render(text, stock: stock)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func render(_ text: String, stock: LabelStock) throws -> Data {
        try Task.checkCancellation()
        guard text.utf16.prefix(maximumUTF16Length + 1).count <= maximumUTF16Length,
              text.prefix(maximumInputLength + 1).count <= maximumInputLength else {
            throw TextLabelError.tooLong
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw TextLabelError.empty }
        let unsupported = text.unicodeScalars.contains { scalar in
            let value = scalar.value
            let isControl = value < 32 || (127...159).contains(value)
            return isControl && scalar != "\t" && !CharacterSet.newlines.contains(scalar)
        }
        guard !unsupported else { throw TextLabelError.unsupportedCharacters }

        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let paragraphs = normalized.components(separatedBy: .newlines)
        let printable = stock.printableBounds
        // A half-point inset absorbs subpixel ink rounding when rasterized.
        let available = printable.insetBy(dx: 0.5, dy: 0.5)
        let layout = try bestLayout(paragraphs, fitting: available.size)
        guard layout.hasGlyphInk else { throw TextLabelError.empty }
        try Task.checkCancellation()

        let page = stock.pageBounds
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "Text Label"]
        let data = UIGraphicsPDFRenderer(bounds: page, format: format).pdfData { drawing in
            drawing.beginPage()
            let context = drawing.cgContext
            context.setFillColor(UIColor.white.cgColor)
            context.fill(page)
            context.translateBy(x: 0, y: page.height)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            let baselineShift = page.height - printable.midY - layout.ink.midY
            for row in layout.rows {
                context.textPosition = CGPoint(x: printable.midX - (row.left + row.right) / 2,
                                               y: row.baseline + baselineShift)
                CTLineDraw(row.line, context)
            }
        }
        try Task.checkCancellation()
        return data
    }

    private static func bestLayout(_ paragraphs: [String], fitting size: CGSize) throws -> Layout {
        var lower = minimumFontSize
        var upper = max(size.width, size.height) * 2
        // Keep short headings on their authored lines at a comfortably legible size.
        let unwrapped = try layout(paragraphs, size: size, fontSize: preferredUnwrappedFontSize, wrap: false)
        let wrap = unwrapped == nil
        guard var best = try layout(paragraphs, size: size, fontSize: lower, wrap: wrap) else {
            throw TextLabelError.doesNotFit
        }
        for _ in 0..<12 {
            try Task.checkCancellation()
            let candidate = (lower + upper) / 2
            if let fitting = try layout(paragraphs, size: size, fontSize: candidate, wrap: wrap) {
                lower = candidate
                best = fitting
            } else {
                upper = candidate
            }
        }
        return best
    }

    private static func layout(_ paragraphs: [String], size: CGSize, fontSize: CGFloat, wrap: Bool) throws -> Layout? {
        let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        let style = NSMutableParagraphStyle()
        style.defaultTabInterval = fontSize * 2
        style.tabStops = []
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .paragraphStyle: style, .foregroundColor: UIColor.black
        ]
        var rows: [Row] = []
        var bounds = CGRect.null
        var hasGlyphInk = false
        var top: CGFloat = 0
        let gap = fontSize * 0.10
        for paragraph in paragraphs {
            try Task.checkCancellation()
            let attributed = NSAttributedString(string: paragraph, attributes: attributes)
            let typesetter = CTTypesetterCreateWithAttributedString(attributed)
            var offset = 0
            repeat {
                let hasIndent = offset == 0 && paragraph.first?.isWhitespace == true
                let length = attributed.length
                let fittingLength = wrap
                    ? lineLength(typesetter, from: offset, length: length, width: size.width)
                    : length
                guard let count = fittingLength else { return nil }
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count))
                offset += count
                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                CTLineGetTypographicBounds(line, &ascent, &descent, nil)
                let ink = CTLineGetImageBounds(line, nil)
                hasGlyphInk = hasGlyphInk || !ink.isEmpty
                let left = ink.isEmpty ? 0 : (hasIndent ? min(0, ink.minX) : ink.minX)
                let right = ink.isEmpty ? 0 : ink.maxX
                guard right - left <= size.width else { return nil }
                let baseline = top - max(ascent, font.ascender)
                let bottom = baseline - max(descent, -font.descender)
                let actual = ink.isEmpty ? CGRect(x: 0, y: bottom, width: 1, height: top - bottom)
                    : ink.offsetBy(dx: 0, dy: baseline)
                bounds = bounds.union(actual)
                if bounds.height > size.height { return nil }
                rows.append(Row(line: line, baseline: baseline, left: left, right: right))
                top = bottom - gap
            } while offset < attributed.length
        }
        return Layout(rows: rows, ink: bounds, hasGlyphInk: hasGlyphInk)
    }

    private static func lineLength(_ typesetter: CTTypesetter, from offset: Int, length: Int, width: CGFloat) -> Int? {
        if length == 0 { return 0 }
        let suggested = CTTypesetterSuggestLineBreak(typesetter, offset, width)
        if suggested > 0 { return suggested }
        let cluster = CTTypesetterSuggestClusterBreak(typesetter, offset, width)
        return cluster > 0 ? cluster : nil
    }
}
