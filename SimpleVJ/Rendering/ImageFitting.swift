import CoreImage

/// 画像を決まった大きさの枠に収めるときの方法。
enum ScaleMode: String, CaseIterable, Identifiable, Sendable {
    /// 全体が収まるように縮小し、余白は黒で埋める
    case fit
    /// 枠を埋めるように拡大・縮小し、はみ出した部分は切り落とす
    case fill

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fit: "Fit（全体を表示）"
        case .fill: "Fill（画面を埋める）"
        }
    }
}

/// 画像を原点 (0, 0) から始まる枠に収める。
enum ImageFitting {
    /// 画像を `size` の枠に収める。戻り値の extent は必ず (0, 0, size) になる。
    /// `background` を nil にすると余白や透明な部分を透明のまま残す（オーバーレイ用）。
    static func fitted(_ image: CIImage, into size: CGSize, mode: ScaleMode, background: CIColor? = .black) -> CIImage {
        let canvas = CGRect(origin: .zero, size: size)
        let backdrop = background.map { CIImage(color: $0).cropped(to: canvas) }
        func finish(_ result: CIImage) -> CIImage {
            backdrop.map { result.composited(over: $0) } ?? result
        }
        let extent = image.extent

        // 生成フィルターなど extent が無限の画像は、拡大・縮小せずに切り抜くだけにする
        guard !extent.isInfinite, extent.width > 0, extent.height > 0,
              size.width > 0, size.height > 0
        else {
            return finish(image.cropped(to: canvas))
        }

        let scaleX = size.width / extent.width
        let scaleY = size.height / extent.height
        let scale = switch mode {
        case .fit: min(scaleX, scaleY)
        case .fill: max(scaleX, scaleY)
        }

        // 原点に寄せてから拡大・縮小し、枠の中央に置く
        let scaledWidth = extent.width * scale
        let scaledHeight = extent.height * scale
        let transform = CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(
                translationX: (size.width - scaledWidth) / 2,
                y: (size.height - scaledHeight) / 2
            ))

        return finish(image
            .transformed(by: transform)
            .cropped(to: canvas))
    }
}
