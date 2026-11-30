import CoreImage
import ImageIO
import UIKit

enum LabelStock: String, CaseIterable, Hashable, Sendable {
    case mm40x30
    case mm50x30
    case mm50x80

    var widthMM: Int { self == .mm40x30 ? 40 : 50 }
    var heightMM: Int { self == .mm50x80 ? 80 : 30 }

    var pageBounds: CGRect {
        CGRect(x: 0, y: 0, width: Double(widthMM) * 72 / 25.4, height: Double(heightMM) * 72 / 25.4)
    }
}

enum LabelRenderer {
    private enum Page {
        case image(CGImageSource)
        case pdf(CGPDFDocument, Int)
        case card(SafariLabelInput.Card)
    }

    private struct TextLayout {
        let text: NSString
        let attributes: [NSAttributedString.Key: Any]
        let height: CGFloat
    }

    private struct Layout {
        let bounds: CGRect
        let printable: CGRect
        let fitWhitespace: Bool
    }

    static func makePDF(
        from input: SafariLabelInput, stock: LabelStock, fitWhitespace: Bool = true
    ) async throws -> Data {
        let worker = Task.detached(priority: .userInitiated) {
            try renderPDF(from: input, stock: stock, fitWhitespace: fitWhitespace)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func renderPDF(from input: SafariLabelInput, stock: LabelStock, fitWhitespace: Bool) throws -> Data {
        try Task.checkCancellation()
        let pages = try pages(for: input)
        let bounds = stock.pageBounds
        let printable = bounds.insetBy(dx: 72 / 25.4, dy: 72 / 25.4)
        let layout = Layout(bounds: bounds, printable: printable, fitWhitespace: fitWhitespace)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "Labels"]
        let renderer = UIGraphicsPDFRenderer(bounds: bounds, format: format)
        let qrContext = CIContext(options: [.cacheIntermediates: false])
        var rendered = true
        let data = renderer.pdfData { context in
            for page in pages {
                if Task.isCancelled { break }
                context.beginPage()
                context.cgContext.setFillColor(UIColor.white.cgColor)
                context.cgContext.fill(bounds)
                rendered = autoreleasepool {
                    draw(page, layout: layout, context: context.cgContext, qrContext: qrContext)
                }
                if !rendered { break }
            }
        }
        try Task.checkCancellation()
        guard rendered else { throw LabelContentError.renderingFailed }
        return data
    }

    private static func pages(for input: SafariLabelInput) throws -> [Page] {
        switch input {
        case .cards(let cards):
            guard !cards.isEmpty else { throw LabelContentError.invalidPreview }
            guard cards.count <= SafariLabelInput.maximumLabels else { throw LabelContentError.tooManyLabels }
            return cards.map(Page.card)
        case .previewImage(let data):
            return [try imagePage(from: data)]
        case .media(let media):
            guard !media.isEmpty else { throw LabelContentError.invalidAttachment }
            var pages: [Page] = []
            for item in media {
                try Task.checkCancellation()
                switch item {
                case .image(let data):
                    pages.append(try imagePage(from: data))
                case .pdf(let data):
                    try appendPDF(data, to: &pages)
                }
                guard pages.count <= SafariLabelInput.maximumLabels else { throw LabelContentError.tooManyLabels }
            }
            return pages
        }
    }

    private static func imagePage(from data: Data) throws -> Page {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let sizes = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = sizes[kCGImagePropertyPixelWidth] as? Int,
              let height = sizes[kCGImagePropertyPixelHeight] as? Int,
              (1...12_000).contains(width), (1...12_000).contains(height),
              width * height <= 50_000_000 else { throw LabelContentError.invalidAttachment }
        return .image(source)
    }

    private static func appendPDF(_ data: Data, to pages: inout [Page]) throws {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
              document.isUnlocked, document.numberOfPages > 0 else { throw LabelContentError.invalidAttachment }
        guard document.numberOfPages <= SafariLabelInput.maximumLabels - pages.count else {
            throw LabelContentError.tooManyLabels
        }
        for index in 1...document.numberOfPages {
            guard let page = document.page(at: index) else { throw LabelContentError.invalidAttachment }
            let box = page.getBoxRect(.cropBox)
            guard box.width.isFinite, box.height.isFinite, box.width > 0, box.height > 0 else {
                throw LabelContentError.invalidAttachment
            }
            pages.append(.pdf(document, index))
        }
    }

    private static func draw(
        _ page: Page, layout: Layout, context: CGContext, qrContext: CIContext
    ) -> Bool {
        let bounds = layout.bounds
        let printable = layout.printable
        switch page {
        case .image(let source):
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1200
            ] as CFDictionary
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return false }
            context.interpolationQuality = .none
            if layout.fitWhitespace, let placement = RasterLabelFitting.placement(
                for: image, in: printable, on: bounds, qrContext: qrContext
            ) {
                UIImage(cgImage: placement.image).draw(in: placement.destination)
                return true
            }
            let output = UIImage(cgImage: image)
            let scale = min(printable.width / output.size.width, printable.height / output.size.height)
            let width = output.size.width * scale
            let height = output.size.height * scale
            output.draw(in: CGRect(x: printable.midX - width / 2, y: printable.midY - height / 2,
                                   width: width, height: height))
        case .pdf(let document, let index):
            guard let page = document.page(at: index) else { return false }
            context.saveGState()
            context.translateBy(x: 0, y: bounds.height)
            context.scaleBy(x: 1, y: -1)
            let target = CGRect(x: printable.minX, y: bounds.height - printable.maxY,
                                width: printable.width, height: printable.height)
            context.clip(to: target)
            context.concatenate(page.getDrawingTransform(.cropBox, rect: target, rotate: 0, preserveAspectRatio: true))
            context.clip(to: page.getBoxRect(.cropBox))
            context.drawPDFPage(page)
            context.restoreGState()
        case .card(let card):
            return drawCard(card, in: printable, context: context, qrContext: qrContext)
        }
        return true
    }

    private static func drawCard(
        _ card: SafariLabelInput.Card, in printable: CGRect, context: CGContext, qrContext: CIContext
    ) -> Bool {
        let portrait = printable.height > printable.width
        let content = printable.insetBy(dx: 2, dy: 2)
        let qrSize = portrait ? min(content.width, content.height * 0.58) : content.width * 0.48
        let gap: CGFloat = 4
        let qrBox = CGRect(x: portrait ? content.midX - qrSize / 2 : content.minX,
                           y: portrait ? content.minY : content.midY - qrSize / 2,
                           width: qrSize, height: qrSize)
        let textBox = portrait
            ? CGRect(x: content.minX, y: qrBox.maxY + gap, width: content.width,
                     height: content.maxY - qrBox.maxY - gap)
            : CGRect(x: qrBox.maxX + gap, y: content.minY, width: content.maxX - qrBox.maxX - gap,
                     height: content.height)
        guard drawQRCode(card.qrTarget, in: qrBox, context: context, qrContext: qrContext) else { return false }
        drawText(card.lines, in: textBox, portrait: portrait)
        if card.bordered {
            context.setStrokeColor(UIColor.black.cgColor)
            context.setLineWidth(0.6)
            context.stroke(printable.insetBy(dx: 0.4, dy: 0.4))
        }
        return true
    }

    private static func drawQRCode(_ target: String, in box: CGRect, context: CGContext, qrContext: CIContext) -> Bool {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return false }
        filter.setValue(Data(target.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let image = filter.outputImage, let bitmap = qrContext.createCGImage(image, from: image.extent) else {
            return false
        }
        // Use whole printer dots for modules and leave a four-module quiet zone.
        let pointsPerDot = 72.0 / 203.0
        let moduleDots = floor(box.width / pointsPerDot / CGFloat(bitmap.width + 8))
        guard moduleDots >= 2 else { return false }
        let size = CGFloat(bitmap.width) * moduleDots * pointsPerDot
        context.interpolationQuality = .none
        UIImage(cgImage: bitmap).draw(in: CGRect(x: box.midX - size / 2, y: box.midY - size / 2,
                                               width: size, height: size))
        return true
    }

    private static func drawText(_ lines: [SafariLabelInput.LabelLine], in box: CGRect, portrait: Bool) {
        let titleSize: CGFloat = portrait ? 11 : 8.5
        let bodySize: CGFloat = portrait ? 9 : 7.5
        var frames: [TextLayout] = []
        for (index, line) in lines.enumerated() {
            let font = index == 0 ? UIFont.boldSystemFont(ofSize: titleSize)
                : (line.italic ? UIFont.italicSystemFont(ofSize: bodySize) : UIFont.systemFont(ofSize: bodySize))
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = index == 0 ? .byCharWrapping : .byWordWrapping
            paragraph.alignment = portrait ? .center : .left
            let text = line.text as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: UIColor.black, .paragraphStyle: paragraph
            ]
            let minimum = ceil(font.lineHeight)
            let wrap = text.boundingRect(with: CGSize(width: box.width, height: box.height),
                                         options: .usesLineFragmentOrigin, attributes: attributes, context: nil)
            let height = max(minimum, ceil(wrap.height))
            frames.append(TextLayout(text: text, attributes: attributes, height: height))
        }
        let required = frames.reduce(0) { $0 + $1.height }
        var top = box.minY + max(0, (box.height - required) / 2)
        for (index, frame) in frames.enumerated() {
            let followingLines = frames.count - index - 1
            let minimumFollowing = CGFloat(followingLines) * ceil(UIFont.systemFont(ofSize: bodySize).lineHeight)
            let height = min(frame.height, max(0, box.maxY - top - minimumFollowing))
            frame.text.draw(with: CGRect(x: box.minX, y: top, width: box.width, height: height),
                            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                            attributes: frame.attributes, context: nil)
            top += height
        }
    }
}
