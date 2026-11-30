import CoreImage

enum RasterLabelFitting {
    struct Placement {
        let image: CGImage
        let destination: CGRect
    }

    static func placement(
        for image: CGImage, in printable: CGRect, on page: CGRect, qrContext: CIContext
    ) -> Placement? {
        guard let pixels = InkBitmap(image), let ink = pixels.bounds(),
              ink.width >= 8, ink.height >= 8 else { return nil }
        let source = pixels.frame
        let safeInk = ink.insetBy(dx: -2, dy: -2).intersection(source)
        guard let protected = protectedQRBounds(for: image, pixels: pixels, context: qrContext) else { return nil }
        let crop: CGRect
        let scale: CGFloat
        if !protected.isNull {
            crop = safeInk.union(protected).intersection(source)
            // The white hardware margin also counts toward a quiet zone.
            scale = min(scaleToFit(safeInk, centeredOn: ink, inside: printable),
                        scaleToFit(protected, centeredOn: ink, inside: page))
        } else {
            // A failed detection shouldn't remove a small code's existing quiet space.
            let padding = ceil(min(ink.width, ink.height) * 4 / 21)
            crop = ink.insetBy(dx: -padding, dy: -padding).intersection(source)
            scale = scaleToFit(crop, centeredOn: ink, inside: printable)
            let originalScale = min(printable.width / source.width, printable.height / source.height)
            if scale <= originalScale { return nil }
        }
        let destination = CGRect(x: printable.midX + (crop.minX - ink.midX) * scale,
                                 y: printable.midY + (crop.minY - ink.midY) * scale,
                                 width: crop.width * scale, height: crop.height * scale)
        guard let cropped = image.cropping(to: crop) else { return nil }
        return Placement(image: cropped, destination: destination)
    }

    private static func scaleToFit(_ area: CGRect, centeredOn ink: CGRect, inside output: CGRect) -> CGFloat {
        let halfWidth = max(ink.midX - area.minX, area.maxX - ink.midX)
        let halfHeight = max(ink.midY - area.minY, area.maxY - ink.midY)
        return min(output.width / (2 * halfWidth), output.height / (2 * halfHeight))
    }

    private static func protectedQRBounds(for image: CGImage, pixels: InkBitmap, context: CIContext) -> CGRect? {
        var area = CGRect.null
        for code in qrCodes(in: image, context: context) {
            guard let version = code.symbolDescriptor?.symbolVersion, (1...40).contains(version) else { return nil }
            let box = CGRect(x: code.bounds.minX, y: pixels.frame.height - code.bounds.maxY,
                             width: code.bounds.width, height: code.bounds.height)
            let modules = CGFloat(17 + 4 * version)
            let quietSpace = ceil(4 * max(box.width, box.height) / modules) + 1
            let outer = box.insetBy(dx: -quietSpace, dy: -quietSpace).integral
            let inner = box.insetBy(dx: -1, dy: -1).integral
            // Leave artwork with an obstructed quiet zone at its original scale and layout.
            guard !pixels.containsInk(between: outer, and: inner) else { return nil }
            area = area.union(outer)
        }
        return area
    }

    static func qrCodes(in image: CGImage, context: CIContext) -> [CIQRCodeFeature] {
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: context, options: [
            CIDetectorAccuracy: CIDetectorAccuracyHigh
        ])
        return detector?.features(in: CIImage(cgImage: image)).compactMap { $0 as? CIQRCodeFeature } ?? []
    }

    struct InkBitmap {
        private let context: CGContext
        private let data: UnsafePointer<UInt8>

        var frame: CGRect { CGRect(x: 0, y: 0, width: context.width, height: context.height) }

        init?(_ image: CGImage) {
            // Callers have already downsampled the image to at most 1200 pixels per side.
            guard image.width <= 1200, image.height <= 1200,
                  let context = CGContext(data: nil, width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                            CGBitmapInfo.byteOrder32Big.rawValue),
                  let data = context.data else { return nil }
            self.context = context
            self.data = UnsafePointer(data.assumingMemoryBound(to: UInt8.self))
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(frame)
            context.draw(image, in: frame)
        }

        private func hasInk(column: Int, row: Int) -> Bool {
            let offset = row * context.bytesPerRow + 4 * column
            // Preserve pale strokes above the near-white noise floor.
            return min(data[offset], data[offset + 1], data[offset + 2]) < 250
        }

        func bounds(in region: CGRect? = nil) -> CGRect? {
            let area = region?.integral.intersection(frame) ?? frame
            guard !area.isEmpty else { return nil }
            var left = context.width
            var right = -1
            var top = context.height
            var bottom = -1
            for row in Int(area.minY)..<Int(area.maxY) {
                for column in Int(area.minX)..<Int(area.maxX) where hasInk(column: column, row: row) {
                    left = min(left, column)
                    right = max(right, column)
                    top = min(top, row)
                    bottom = row
                }
            }
            guard right >= left else { return nil }
            return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        }

        func textBands(in area: CGRect, mergeGap: CGFloat) -> [CGRect] {
            let area = area.integral.intersection(frame)
            guard !area.isEmpty else { return [] }
            var bands: [CGRect] = []
            for row in Int(area.minY)..<Int(area.maxY) {
                let stripe = CGRect(x: area.minX, y: CGFloat(row), width: area.width, height: 1)
                guard let ink = bounds(in: stripe) else { continue }
                if let last = bands.last, ink.minY - last.maxY <= mergeGap {
                    bands[bands.count - 1] = last.union(ink)
                } else {
                    bands.append(ink)
                }
            }
            return bands
        }

        func containsInk(between outer: CGRect, and inner: CGRect) -> Bool {
            let area = outer.intersection(frame)
            guard !area.isEmpty else { return false }
            for row in Int(area.minY)..<Int(area.maxY) {
                for column in Int(area.minX)..<Int(area.maxX) where !inner.contains(CGPoint(x: column, y: row)) {
                    if hasInk(column: column, row: row) { return true }
                }
            }
            return false
        }
    }
}
