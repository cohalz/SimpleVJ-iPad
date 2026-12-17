import CoreImage
import UIKit

/// 文字の素材の設定。ライブラリの一覧（library.json）に保存する。
struct TextSpec: Codable, Hashable, Sendable {
    static let sizeRange: ClosedRange<Double> = 0.05...0.5

    var text: String
    var font: TextFont = .gothic
    /// 文字の高さ（画面の高さに対する割合）
    var sizeRatio: Double = 0.15
    var position: TextPosition = .center
    var color: TextColor = .white

    init(text: String, font: TextFont = .gothic, sizeRatio: Double = 0.15, position: TextPosition = .center, color: TextColor = .white) {
        self.text = text
        self.font = font
        self.sizeRatio = Self.clampSize(sizeRatio)
        self.position = position
        self.color = color
    }

    var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func clampSize(_ value: Double) -> Double {
        guard value.isFinite else { return 0.15 }
        return min(max(value, sizeRange.lowerBound), sizeRange.upperBound)
    }
}

enum TextFont: String, Codable, CaseIterable, Identifiable, Sendable {
    // 保存した文字の素材が読めなくならないよう、既存の case 名（rawValue）は変えない
    case gothic
    case gothicLight
    case mincho
    case minchoLight
    case rounded
    case system
    case futura
    case avenirHeavy
    case avenirCondensedHeavy
    case helveticaBold
    case rockwellBold
    case didotBold
    case bodoniBold
    case copperplateBold
    case typewriterBold
    case chalkduster
    case markerFelt
    case bradleyHand
    case snellRoundhand
    case zapfino
    case monospaced
    case courierBold

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .gothic: "ゴシック"
        case .gothicLight: "ゴシック細"
        case .mincho: "明朝"
        case .minchoLight: "明朝細"
        case .rounded: "丸ゴシック"
        case .system: "システム"
        case .futura: "Futura"
        case .avenirHeavy: "Avenir Next Heavy"
        case .avenirCondensedHeavy: "Avenir Next Condensed"
        case .helveticaBold: "Helvetica Neue Bold"
        case .rockwellBold: "Rockwell Bold"
        case .didotBold: "Didot Bold"
        case .bodoniBold: "Bodoni 72 Bold"
        case .copperplateBold: "Copperplate Bold"
        case .typewriterBold: "American Typewriter"
        case .chalkduster: "Chalkduster"
        case .markerFelt: "Marker Felt"
        case .bradleyHand: "Bradley Hand"
        case .snellRoundhand: "Snell Roundhand"
        case .zapfino: "Zapfino"
        case .monospaced: "等幅（Menlo）"
        case .courierBold: "Courier New Bold"
        }
    }

    /// PostScript 名。システムのフォントは nil。
    var postScriptName: String? {
        switch self {
        case .gothic: "HiraginoSans-W6"
        case .gothicLight: "HiraginoSans-W3"
        case .mincho: "HiraMinProN-W6"
        case .minchoLight: "HiraMinProN-W3"
        case .rounded: "HiraMaruProN-W4"
        case .system: nil
        case .futura: "Futura-Bold"
        case .avenirHeavy: "AvenirNext-Heavy"
        case .avenirCondensedHeavy: "AvenirNextCondensed-Heavy"
        case .helveticaBold: "HelveticaNeue-Bold"
        case .rockwellBold: "Rockwell-Bold"
        case .didotBold: "Didot-Bold"
        case .bodoniBold: "BodoniSvtyTwoITCTT-Bold"
        case .copperplateBold: "Copperplate-Bold"
        case .typewriterBold: "AmericanTypewriter-Bold"
        case .chalkduster: "Chalkduster"
        case .markerFelt: "MarkerFelt-Wide"
        case .bradleyHand: "BradleyHandITCTT-Bold"
        case .snellRoundhand: "SnellRoundhand-Black"
        case .zapfino: "Zapfino"
        case .monospaced: "Menlo-Bold"
        case .courierBold: "CourierNewPS-BoldMT"
        }
    }

    /// 指定の大きさのフォント。見つからないときはシステムの太字にする（落ちないように）。
    func uiFont(size: CGFloat) -> UIFont {
        if let name = postScriptName, let font = UIFont(name: name, size: size) {
            return font
        }
        return UIFont.systemFont(ofSize: size, weight: .bold)
    }
}

/// 3×3 の配置
enum TextPosition: String, Codable, CaseIterable, Identifiable, Sendable {
    case topLeading, top, topTrailing
    case leading, center, trailing
    case bottomLeading, bottom, bottomTrailing

    var id: String { rawValue }

    /// 横の位置（0 = 左、0.5 = 中央、1 = 右）
    var horizontal: CGFloat {
        switch self {
        case .topLeading, .leading, .bottomLeading: 0
        case .top, .center, .bottom: 0.5
        case .topTrailing, .trailing, .bottomTrailing: 1
        }
    }

    /// 縦の位置（0 = 上、0.5 = 中央、1 = 下）
    var vertical: CGFloat {
        switch self {
        case .topLeading, .top, .topTrailing: 0
        case .leading, .center, .trailing: 0.5
        case .bottomLeading, .bottom, .bottomTrailing: 1
        }
    }

    var textAlignment: NSTextAlignment {
        switch horizontal {
        case 0: .left
        case 1: .right
        default: .center
        }
    }
}

enum TextColor: String, Codable, CaseIterable, Identifiable, Sendable {
    case white, black, red, yellow, cyan, pink

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .white: "白"
        case .black: "黒"
        case .red: "赤"
        case .yellow: "黄"
        case .cyan: "水色"
        case .pink: "ピンク"
        }
    }

    var uiColor: UIColor {
        switch self {
        case .white: .white
        case .black: .black
        case .red: UIColor(red: 1, green: 0.15, blue: 0.15, alpha: 1)
        case .yellow: UIColor(red: 1, green: 0.9, blue: 0.1, alpha: 1)
        case .cyan: UIColor(red: 0.2, green: 0.9, blue: 1, alpha: 1)
        case .pink: UIColor(red: 1, green: 0.3, blue: 0.75, alpha: 1)
        }
    }
}

/// 文字の設定を、黒い背景の画像にする
enum TextRenderer {
    /// 画面の端から文字までの余白（画面の短い辺に対する割合）
    static let marginRatio: CGFloat = 0.05

    /// `transparent` を true にすると背景を透明にする（オーバーレイで映像に重ねるとき）
    static func cgImage(_ spec: TextSpec, size: CGSize, transparent: Bool = false) -> CGImage? {
        guard size.width >= 1, size.height >= 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = !transparent
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { context in
            if !transparent {
                UIColor.black.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }
            guard !spec.isEmpty else { return }
            let layout = layout(spec, in: size)
            layout.text.draw(with: layout.frame, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        return image.cgImage
    }

    static func ciImage(_ spec: TextSpec, size: CGSize, transparent: Bool = false) -> CIImage? {
        cgImage(spec, size: size, transparent: transparent).map { CIImage(cgImage: $0) }
    }

    /// 文字を置く枠と、大きさを決めた文字列。はみ出すときは入るまで縮める。
    static func layout(_ spec: TextSpec, in size: CGSize) -> (text: NSAttributedString, frame: CGRect, fontSize: CGFloat) {
        let margin = min(size.width, size.height) * marginRatio
        let available = CGSize(width: size.width - margin * 2, height: size.height - margin * 2)
        // 指定は「文字の高さ」なので、描くときと同じ測り方（行間を含む）で 1 行がその高さになる大きさを求める
        // （UIFont.lineHeight は行間を含まず、ヒラギノなどは実際の 1 行より低く出るため使わない）
        let targetLineHeight = size.height * spec.sizeRatio
        var sample = spec
        sample.text = "あAg"
        let referenceHeight = measure(attributed(sample, fontSize: 100), width: .greatestFiniteMagnitude).height
        var fontSize = 100 * targetLineHeight / max(referenceHeight, 1)

        var text = attributed(spec, fontSize: fontSize)
        var bounds = measure(text, width: available.width)
        // 枠に入らないときは縮める（最小 8pt まで）
        var attempts = 0
        while (bounds.width > available.width + 0.5 || bounds.height > available.height + 0.5), fontSize > 8, attempts < 40 {
            let scale = min(available.width / max(bounds.width, 1), available.height / max(bounds.height, 1), 0.95)
            fontSize = max(8, fontSize * scale)
            text = attributed(spec, fontSize: fontSize)
            bounds = measure(text, width: available.width)
            attempts += 1
        }

        let frame = CGRect(
            x: margin + (available.width - bounds.width) * spec.position.horizontal,
            y: margin + (available.height - bounds.height) * spec.position.vertical,
            width: bounds.width,
            height: bounds.height
        )
        return (text, frame, fontSize)
    }

    private static func attributed(_ spec: TextSpec, fontSize: CGFloat) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = spec.position.textAlignment
        return NSAttributedString(string: spec.text, attributes: [
            .font: spec.font.uiFont(size: fontSize),
            .foregroundColor: spec.color.uiColor,
            .paragraphStyle: paragraph,
        ])
    }

    /// 1 行ごとの幅は `width` まで。長い行は折り返して測る。
    private static func measure(_ text: NSAttributedString, width: CGFloat) -> CGSize {
        let rect = text.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        return CGSize(width: ceil(rect.width), height: ceil(rect.height))
    }
}

/// デッキに読み込んだ文字の素材。読み込み時に 1 回だけ画像にする。
struct TextSource: FrameSource {
    let image: CIImage
    var contentBounds: CGRect?

    static func open(_ spec: TextSpec, maxLongSide: CGFloat, transparent: Bool = false) async throws -> TextSource {
        // 処理解像度の 16:9 の大きさで描く
        let size = CGSize(width: maxLongSide.rounded(), height: (maxLongSide * 9 / 16).rounded())
        return try await Task.detached(priority: .userInitiated) {
            guard let image = TextRenderer.ciImage(spec, size: size, transparent: transparent) else { throw TextSourceError.renderFailed }
            let bounds = spec.isEmpty ? nil : ContentBounds.fromTopLeft(TextRenderer.layout(spec, in: size).frame, imageSize: size)
            return TextSource(image: image, contentBounds: bounds)
        }.value
    }

    func frame(at time: TimeInterval) -> CIImage? {
        image
    }
}

enum TextSourceError: Error {
    case renderFailed
    case missingSpec
}
