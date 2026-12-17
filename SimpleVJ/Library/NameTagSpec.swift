import CoreImage
import ImageIO
import UIKit

/// 名札の素材の設定（アイコン 1 枚と DJ 名をまとめたもの）。ライブラリの一覧（library.json）に保存する。
/// アイコンの画像は、素材のファイル（MediaItem.fileName）として名札ごとに写しを持つ。
struct NameTagSpec: Codable, Hashable, Sendable {
    /// 選べる大きさ（名札の高さ。画面の高さに対する割合）
    static let sizeRange: ClosedRange<Double> = 0.1...0.6

    var name: String
    var font: TextFont = .gothic
    var color: TextColor = .white
    var iconShape: NameTagIconShape = .circle
    var arrangement: NameTagArrangement = .horizontal
    /// 名札の高さ（画面の高さに対する割合）
    var sizeRatio: Double = 0.25
    var position: TextPosition = .center

    init(
        name: String,
        font: TextFont = .gothic,
        color: TextColor = .white,
        iconShape: NameTagIconShape = .circle,
        arrangement: NameTagArrangement = .horizontal,
        sizeRatio: Double = 0.25,
        position: TextPosition = .center
    ) {
        self.name = name
        self.font = font
        self.color = color
        self.iconShape = iconShape
        self.arrangement = arrangement
        self.sizeRatio = Self.clampSize(sizeRatio)
        self.position = position
    }

    /// 名前が空白だけか
    var isNameEmpty: Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func clampSize(_ value: Double) -> Double {
        guard value.isFinite else { return 0.25 }
        return min(max(value, sizeRange.lowerBound), sizeRange.upperBound)
    }
}

/// アイコンの形
enum NameTagIconShape: String, Codable, CaseIterable, Identifiable, Sendable {
    case circle
    case square

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .circle: "丸"
        case .square: "四角"
        }
    }
}

/// アイコンと名前の並べ方
enum NameTagArrangement: String, Codable, CaseIterable, Identifiable, Sendable {
    /// アイコンの右に名前
    case horizontal
    /// アイコンの下に名前
    case vertical

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .horizontal: "横（アイコンの右に名前）"
        case .vertical: "縦（アイコンの下に名前）"
        }
    }
}

/// 名札の設定を画像にする
enum NameTagRenderer {
    /// 画面の端から名札までの余白（画面の短い辺に対する割合）。文字の素材と同じ
    static let marginRatio: CGFloat = TextRenderer.marginRatio

    /// 名札の中の置き場所（UIKit の座標。左上が原点）
    struct Layout: Equatable {
        /// アイコンを置く正方形。アイコンがなければ nil
        var icon: CGRect?
        /// 名前を描く枠。名前が空なら nil
        var name: CGRect?
        var fontSize: CGFloat
        /// アイコンと名前を合わせた枠
        var bounds: CGRect
    }

    /// アイコンと名前の置き場所を決める。指定の大きさが余白の内側に入らないときは、全体を同じ割合で縮める
    static func layout(_ spec: NameTagSpec, hasIcon: Bool, in size: CGSize) -> Layout {
        let margin = min(size.width, size.height) * marginRatio
        let available = CGSize(width: max(size.width - margin * 2, 1), height: max(size.height - margin * 2, 1))
        let height = size.height * CGFloat(spec.sizeRatio)
        let hasName = !spec.isNameEmpty

        // 名札の高さ `height` のときの、アイコンの一辺・名前の行の高さ・間のすき間
        let iconSide: CGFloat
        let lineHeight: CGFloat
        let gap: CGFloat
        switch (spec.arrangement, hasIcon, hasName) {
        case (_, true, false):
            iconSide = height; lineHeight = 0; gap = 0
        case (_, false, _):
            iconSide = 0; lineHeight = height * 0.5; gap = 0
        case (.horizontal, true, true):
            iconSide = height; lineHeight = height * 0.45; gap = height * 0.15
        case (.vertical, true, true):
            iconSide = height * 0.68; lineHeight = height * 0.27; gap = height * 0.05
        }

        var fontSize = hasName ? fontSize(for: spec, lineHeight: lineHeight) : 0
        var nameSize = hasName ? measure(attributed(spec, fontSize: fontSize)) : .zero
        var icon = iconSide
        var spacing = gap

        func total() -> CGSize {
            switch spec.arrangement {
            case .horizontal:
                CGSize(width: icon + spacing + nameSize.width, height: max(icon, nameSize.height))
            case .vertical:
                CGSize(width: max(icon, nameSize.width), height: icon + spacing + nameSize.height)
            }
        }

        // 入らないときは、アイコン・すき間・文字を同じ割合で縮める
        var whole = total()
        if whole.width > available.width || whole.height > available.height {
            let scale = min(available.width / max(whole.width, 1), available.height / max(whole.height, 1))
            icon *= scale
            spacing *= scale
            if hasName {
                fontSize = max(4, fontSize * scale)
                nameSize = measure(attributed(spec, fontSize: fontSize))
            }
            whole = total()
        }

        let origin = CGPoint(
            x: margin + (available.width - whole.width) * spec.position.horizontal,
            y: margin + (available.height - whole.height) * spec.position.vertical
        )
        let bounds = CGRect(origin: origin, size: whole)

        var iconRect: CGRect?
        var nameRect: CGRect?
        switch spec.arrangement {
        case .horizontal:
            if hasIcon {
                iconRect = CGRect(x: bounds.minX, y: bounds.midY - icon / 2, width: icon, height: icon)
            }
            if hasName {
                let x = hasIcon ? bounds.minX + icon + spacing : bounds.minX
                nameRect = CGRect(x: x, y: bounds.midY - nameSize.height / 2, width: nameSize.width, height: nameSize.height)
            }
        case .vertical:
            if hasIcon {
                iconRect = CGRect(x: bounds.midX - icon / 2, y: bounds.minY, width: icon, height: icon)
            }
            if hasName {
                let y = hasIcon ? bounds.minY + icon + spacing : bounds.minY
                nameRect = CGRect(x: bounds.midX - nameSize.width / 2, y: y, width: nameSize.width, height: nameSize.height)
            }
        }
        return Layout(icon: iconRect, name: nameRect, fontSize: fontSize, bounds: bounds)
    }

    /// `transparent` を true にすると背景を透明にする（オーバーレイで映像に重ねるとき）
    static func cgImage(_ spec: NameTagSpec, icon: CGImage?, size: CGSize, transparent: Bool = false) -> CGImage? {
        guard size.width >= 1, size.height >= 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = !transparent
        let layout = layout(spec, hasIcon: icon != nil, in: size)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { context in
            let cg = context.cgContext
            if !transparent {
                UIColor.black.setFill()
                cg.fill(CGRect(origin: .zero, size: size))
            }
            if let icon, let rect = layout.icon {
                cg.saveGState()
                let clip = switch spec.iconShape {
                case .circle: UIBezierPath(ovalIn: rect)
                case .square: UIBezierPath(roundedRect: rect, cornerRadius: rect.width * 0.08)
                }
                clip.addClip()
                // 正方形を埋めるように拡大し、はみ出した所は切り落とす（写真の向きは読み込み時に直してある）
                let aspectFill = aspectFillRect(imageSize: CGSize(width: icon.width, height: icon.height), in: rect)
                UIImage(cgImage: icon).draw(in: aspectFill)
                cg.restoreGState()
            }
            if let rect = layout.name {
                attributed(spec, fontSize: layout.fontSize)
                    .draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            }
        }
        return image.cgImage
    }

    static func ciImage(_ spec: NameTagSpec, icon: CGImage?, size: CGSize, transparent: Bool = false) -> CIImage? {
        cgImage(spec, icon: icon, size: size, transparent: transparent).map { CIImage(cgImage: $0) }
    }

    /// アイコンの画像を、長い辺が `maxPixelSize` 以下になるよう縮めて読む（写真の向きも直す）。読めなければ nil
    static func loadIcon(url: URL, maxPixelSize: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(maxPixelSize, 16),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func aspectFillRect(imageSize: CGSize, in rect: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return rect }
        let scale = max(rect.width / imageSize.width, rect.height / imageSize.height)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }

    /// 1 行の高さ（行間を含む）が `lineHeight` になるフォントの大きさ（文字の素材と同じ測り方）
    private static func fontSize(for spec: NameTagSpec, lineHeight: CGFloat) -> CGFloat {
        var sample = spec
        sample.name = "あAg"
        let reference = measure(attributed(sample, fontSize: 100)).height
        return max(4, 100 * lineHeight / max(reference, 1))
    }

    /// 名前は改行を入れても 1 行にまとめて描く
    private static func attributed(_ spec: NameTagSpec, fontSize: CGFloat) -> NSAttributedString {
        let oneLine = spec.name
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return NSAttributedString(string: oneLine, attributes: [
            .font: spec.font.uiFont(size: fontSize),
            .foregroundColor: spec.color.uiColor,
        ])
    }

    private static func measure(_ text: NSAttributedString) -> CGSize {
        let rect = text.boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        return CGSize(width: ceil(rect.width), height: ceil(rect.height))
    }
}

/// デッキやオーバーレイに読み込んだ名札の素材。読み込み時に 1 回だけ画像にする
struct NameTagSource: FrameSource {
    let image: CIImage
    var contentBounds: CGRect?

    /// `iconURL` が nil か読めないときは、名前だけの名札にする
    static func open(_ spec: NameTagSpec, iconURL: URL?, maxLongSide: CGFloat, transparent: Bool = false) async throws -> NameTagSource {
        let size = CGSize(width: maxLongSide.rounded(), height: (maxLongSide * 9 / 16).rounded())
        return try await Task.detached(priority: .userInitiated) {
            // アイコンは名札の高さの 2 倍まであれば十分にきれい
            let icon = iconURL.flatMap { NameTagRenderer.loadIcon(url: $0, maxPixelSize: size.height * CGFloat(spec.sizeRatio) * 2) }
            guard let image = NameTagRenderer.ciImage(spec, icon: icon, size: size, transparent: transparent) else {
                throw NameTagSourceError.renderFailed
            }
            let layout = NameTagRenderer.layout(spec, hasIcon: icon != nil, in: size)
            let bounds = ContentBounds.fromTopLeft(layout.bounds, imageSize: size, paddingRatio: 0.01)
            return NameTagSource(image: image, contentBounds: bounds)
        }.value
    }

    func frame(at time: TimeInterval) -> CIImage? {
        image
    }
}

/// 名札を直すときのアイコンの扱い
enum NameTagIconChange: Equatable, Sendable {
    case keep
    case remove
    /// この画像を写して、新しいアイコンにする
    case copy(URL)
}

enum NameTagSourceError: Error {
    case renderFailed
    case missingSpec
}
