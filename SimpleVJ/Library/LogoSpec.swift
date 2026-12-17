import CoreGraphics
import CoreImage
import UIKit

/// ロゴの素材の設定。ロゴの形はアプリに入れたもの（BundledLogo）で、色・大きさ・位置だけを選ぶ。
struct LogoSpec: Codable, Hashable, Sendable {
    /// 選べる大きさ（画面の幅に対するロゴの幅の割合）
    static let sizeRange: ClosedRange<Double> = 0.1...0.9

    var color: TextColor = .white
    /// 画面の幅に対するロゴの幅の割合
    var sizeRatio: Double = 0.5 {
        didSet { sizeRatio = min(max(sizeRatio, Self.sizeRange.lowerBound), Self.sizeRange.upperBound) }
    }
    var position: TextPosition = .center
}

/// アプリに入れているロゴの形
enum BundledLogo {
    /// SVG の path の d 属性。再生の三角と「VJ」を並べた、このアプリのために描いた図形。
    /// 自分のロゴに替えるときは、ここに SVG の path を入れる（1 つの path にまとめておく）
    static let pathData = "M0,0L87,50L0,100Z"
        + "M100,0L126,0L150,64L174,0L200,0L163,100L137,100Z"
        + "M262,0L288,0L288,64a36,36,0,0,1-72,0L242,64a10,10,0,0,0,20,0Z"

    /// ロゴの形。外枠の左上が原点になるようにずらしてある。読めなければ nil（テストで読めることを確かめている）
    nonisolated(unsafe) static let path: CGPath? = {
        guard let parsed = try? SVGPath.parse(pathData) else { return nil }
        let bounds = parsed.boundingBoxOfPath
        var transform = CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY)
        return parsed.copy(using: &transform)
    }()

    /// ロゴの大きさ（パスの座標の単位）
    static var size: CGSize { path?.boundingBoxOfPath.size ?? .zero }
}

/// ロゴの設定を画像にする
enum LogoRenderer {
    /// 画面の端からロゴまでの余白（画面の短い辺に対する割合）。文字の素材と同じ
    static let marginRatio: CGFloat = TextRenderer.marginRatio

    /// ロゴを置く枠。指定の大きさが入らないときは、余白の内側に入るまで縮める
    static func frame(_ spec: LogoSpec, in size: CGSize, logoSize: CGSize = BundledLogo.size) -> CGRect {
        guard logoSize.width > 0, logoSize.height > 0 else { return .zero }
        let margin = min(size.width, size.height) * marginRatio
        let available = CGSize(width: max(size.width - margin * 2, 1), height: max(size.height - margin * 2, 1))
        var width = size.width * spec.sizeRatio
        width = min(width, available.width, available.height * logoSize.width / logoSize.height)
        let height = width * logoSize.height / logoSize.width
        return CGRect(
            x: margin + (available.width - width) * spec.position.horizontal,
            y: margin + (available.height - height) * spec.position.vertical,
            width: width,
            height: height
        )
    }

    /// `transparent` を true にすると背景を透明にする（オーバーレイで映像に重ねるとき）
    static func cgImage(_ spec: LogoSpec, size: CGSize, transparent: Bool = false) -> CGImage? {
        guard size.width >= 1, size.height >= 1, let path = BundledLogo.path else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = !transparent
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let rect = frame(spec, in: size)
        let logoSize = BundledLogo.size
        let image = renderer.image { context in
            let cg = context.cgContext
            if !transparent {
                UIColor.black.setFill()
                cg.fill(CGRect(origin: .zero, size: size))
            }
            // パスの座標（左上が原点、下向きが +y）を、そのまま画面の座標に拡大して置く
            cg.translateBy(x: rect.minX, y: rect.minY)
            cg.scaleBy(x: rect.width / logoSize.width, y: rect.height / logoSize.height)
            cg.addPath(path)
            cg.setFillColor(spec.color.uiColor.cgColor)
            // SVG の既定の塗り方（nonzero）にそろえる
            cg.fillPath(using: .winding)
        }
        return image.cgImage
    }

    static func ciImage(_ spec: LogoSpec, size: CGSize, transparent: Bool = false) -> CIImage? {
        cgImage(spec, size: size, transparent: transparent).map { CIImage(cgImage: $0) }
    }
}

/// デッキに読み込んだロゴの素材。読み込み時に処理解像度で 1 回だけ描く（拡大してもぼやけない）
struct LogoSource: FrameSource {
    let image: CIImage
    var contentBounds: CGRect?

    static func open(_ spec: LogoSpec, maxLongSide: CGFloat, transparent: Bool = false) async throws -> LogoSource {
        let size = CGSize(width: maxLongSide.rounded(), height: (maxLongSide * 9 / 16).rounded())
        return try await Task.detached(priority: .userInitiated) {
            guard let image = LogoRenderer.ciImage(spec, size: size, transparent: transparent) else { throw LogoSourceError.renderFailed }
            let bounds = ContentBounds.fromTopLeft(LogoRenderer.frame(spec, in: size), imageSize: size, paddingRatio: 0.005)
            return LogoSource(image: image, contentBounds: bounds)
        }.value
    }

    func frame(at time: TimeInterval) -> CIImage? {
        image
    }
}

enum LogoSourceError: Error {
    case renderFailed
    case missingSpec
}
