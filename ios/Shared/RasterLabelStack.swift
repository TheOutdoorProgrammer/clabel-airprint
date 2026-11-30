import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

enum RasterLabelStack {
    private static let pointPerDot = CGFloat(72.0 / 203)
    private static let quietModules = 4

    private struct Artwork {
        let code: CGImage
        let sourceWidth: CGFloat
        let lines: [CGRect]

        var modules: Int { code.width }
    }

    private struct Layout {
        let moduleDots: Int
        let textScale: CGFloat
        let textPixelsHigh: CGFloat
        let gap: CGFloat
        let score: CGFloat
    }

    static func draw(
        _ image: CGImage, in output: LabelRenderer.Layout, context: CGContext, qrContext: CIContext
    ) -> Bool {
        let (page, printable, fit) = (output.bounds, output.printable, output.fitWhitespace)
        guard let art = artwork(in: image, context: qrContext),
              let layout = layout(for: art, image: image, on: page, in: printable, fit: fit) else { return false }
        let lineImages = art.lines.compactMap { image.cropping(to: $0) }
        guard lineImages.count == art.lines.count else { return false }
        let pitch = CGFloat(layout.moduleDots) * pointPerDot
        let symbolSize = CGFloat(art.modules) * pitch
        let quiet = CGFloat(quietModules) * pitch
        let height = symbolSize + 2 * quiet + layout.gap + layout.textPixelsHigh * layout.textScale
        let minTop = max(page.minY, printable.minY - quiet)
        let centered = min(page.midY - height / 2, printable.maxY - height - pointPerDot)
        let top = ceil(max(minTop, centered) / pointPerDot) * pointPerDot
        let left = ((page.midX - symbolSize / 2) / pointPerDot).rounded() * pointPerDot
        context.interpolationQuality = .none
        UIImage(cgImage: art.code).draw(in: CGRect(x: left, y: top + quiet, width: symbolSize, height: symbolSize))
        let textTop = top + symbolSize + 2 * quiet + layout.gap
        drawLines(lineImages, artwork: art, startingAt: CGPoint(x: page.midX, y: textTop), layout: layout, fit: fit)
        return true
    }

    private static func artwork(in image: CGImage, context: CIContext) -> Artwork? {
        let codes = RasterLabelFitting.qrCodes(in: image, context: context)
        guard codes.count == 1, let code = codes.first,
              let descriptor = code.symbolDescriptor, (1...40).contains(descriptor.symbolVersion),
              let pixels = RasterLabelFitting.InkBitmap(image) else { return nil }
        let modules = 17 + descriptor.symbolVersion * 4
        let box = CGRect(x: code.bounds.minX, y: pixels.frame.height - code.bounds.maxY,
                         width: code.bounds.width, height: code.bounds.height)
        let step = min(box.width, box.height) / CGFloat(modules)
        guard step >= 2, pixels.frame.insetBy(dx: -1, dy: -1).contains(box),
              isAligned(code, tolerance: max(1.5, step / 2)),
              let generated = barcode(descriptor, modules: modules, context: context) else { return nil }
        let codeArea = box.insetBy(dx: -1, dy: -1).integral.intersection(pixels.frame)
        guard let textArea = separateInk(outside: codeArea, in: pixels) else { return nil }
        let lines = pixels.textBands(in: textArea, mergeGap: max(2, floor(step)))
        guard (1...10).contains(lines.count),
              lines.allSatisfy({ $0.height >= 3 && $0.width >= 1.4 * $0.height }) else { return nil }
        return Artwork(code: generated, sourceWidth: box.width, lines: lines)
    }

    private static func isAligned(_ code: CIQRCodeFeature, tolerance: CGFloat) -> Bool {
        // A rotated code's bounding box can also contain unrelated ink.
        abs(code.topLeft.y - code.topRight.y) <= tolerance &&
            abs(code.bottomLeft.y - code.bottomRight.y) <= tolerance &&
            abs(code.topLeft.x - code.bottomLeft.x) <= tolerance &&
            abs(code.topRight.x - code.bottomRight.x) <= tolerance &&
            abs(code.bounds.width - code.bounds.height) <= tolerance
    }

    private static func barcode(_ descriptor: CIQRCodeDescriptor, modules: Int, context: CIContext) -> CGImage? {
        let filter = CIFilter.barcodeGenerator()
        filter.barcodeDescriptor = descriptor
        guard let code = filter.outputImage else { return nil }
        let extra = code.extent.width - CGFloat(modules)
        // Replace Core Image's built-in border with a four-module quiet zone.
        guard code.extent.width == code.extent.height, extra == 0 || extra == 2 else { return nil }
        return context.createCGImage(code, from: code.extent.insetBy(dx: extra / 2, dy: extra / 2))
    }

    private static func separateInk(outside code: CGRect, in pixels: RasterLabelFitting.InkBitmap) -> CGRect? {
        let source = pixels.frame
        let strips = [
            CGRect(x: 0, y: 0, width: code.minX, height: source.height),
            CGRect(x: code.maxX, y: 0, width: source.maxX - code.maxX, height: source.height),
            CGRect(x: code.minX, y: 0, width: code.width, height: code.minY),
            CGRect(x: code.minX, y: code.maxY, width: code.width, height: source.maxY - code.maxY)
        ]
        let text = strips.compactMap { pixels.bounds(in: $0) }.reduce(CGRect.null) { $0.union($1) }
        guard !text.isNull, !text.intersects(code.insetBy(dx: -2, dy: -2)) else { return nil }
        return text
    }

    private static func lineGap(for line: CGRect, after previous: CGRect, fit: Bool) -> CGFloat {
        let gap = line.minY - previous.maxY
        return fit ? min(gap, min(line.height, previous.height) / 4) : gap
    }

    private static func layout(
        for art: Artwork, image: CGImage, on page: CGRect, in printable: CGRect, fit: Bool
    ) -> Layout? {
        guard let first = art.lines.first, let longest = art.lines.map(\.width).max() else { return nil }
        let gaps = zip(art.lines, art.lines.dropFirst()).map { lineGap(for: $1, after: $0, fit: fit) }
        let height = art.lines.reduce(0) { $0 + $1.height } + gaps.reduce(0, +)
        let naturalScale = min(printable.width / CGFloat(image.width), printable.height / CGFloat(image.height))
        let gap = fit ? 1.5 : max(1.5, min(first.height * naturalScale / 4, 3))
        let zoneModules = CGFloat(art.modules + 2 * quietModules)
        let pageDots = (page.width - pointPerDot) / (zoneModules * pointPerDot)
        let printDots = (printable.width - pointPerDot) / (CGFloat(art.modules) * pointPerDot)
        let originalDots = (art.sourceWidth * naturalScale / CGFloat(art.modules) / pointPerDot).rounded()
        let maxDots = Int(min(pageDots, printDots, fit ? pageDots : max(2, originalDots)))
        guard maxDots >= 2 else { return nil }

        var best: Layout?
        for dots in stride(from: maxDots, through: 2, by: -1) {
            let pitch = CGFloat(dots) * pointPerDot
            let minTop = max(page.minY, printable.minY - CGFloat(quietModules) * pitch)
            let availableHeight = printable.maxY - minTop - zoneModules * pitch - gap - pointPerDot
            let permitted = fit ? CGFloat.greatestFiniteMagnitude : naturalScale
            let textScale = min(printable.width / longest, availableHeight / height, permitted)
            guard textScale > 0 else { continue }
            // Favor layouts that enlarge both the code and the lettering.
            let score = min(textScale, CGFloat(art.modules) * pitch / art.sourceWidth)
            if best == nil || score > (best?.score ?? 0) {
                best = Layout(moduleDots: dots, textScale: textScale, textPixelsHigh: height, gap: gap, score: score)
            }
        }
        return best
    }

    private static func drawLines(
        _ images: [CGImage], artwork: Artwork, startingAt origin: CGPoint, layout: Layout, fit: Bool
    ) {
        var top = origin.y
        for (index, image) in images.enumerated() {
            let line = artwork.lines[index]
            if index > 0 {
                top += lineGap(for: line, after: artwork.lines[index - 1], fit: fit) * layout.textScale
            }
            let width = line.width * layout.textScale
            let height = line.height * layout.textScale
            UIImage(cgImage: image).draw(in: CGRect(x: origin.x - width / 2, y: top, width: width, height: height))
            top += height
        }
    }
}
