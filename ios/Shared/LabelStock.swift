import CoreGraphics

enum LabelStock: String, CaseIterable, Hashable, Sendable {
    case mm40x30
    case mm50x30
    case mm50x80

    var widthMM: Int { self == .mm40x30 ? 40 : 50 }
    var heightMM: Int { self == .mm50x80 ? 80 : 30 }

    var pageBounds: CGRect {
        CGRect(x: 0, y: 0, width: Double(widthMM) * 72 / 25.4, height: Double(heightMM) * 72 / 25.4)
    }

    var printableBounds: CGRect {
        pageBounds.insetBy(dx: 72 / 25.4, dy: 72 / 25.4)
    }
}
