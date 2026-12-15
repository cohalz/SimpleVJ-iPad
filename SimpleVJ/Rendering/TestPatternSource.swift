import CoreImage
import CoreImage.CIFilterBuiltins

/// 素材の取り込み（Step 3・4）ができるまでの仮の素材。
/// 左上にラベル、横に流れる白い帯を描く。上下左右の向きと動きを目で確かめるのに使う。
struct TestPatternSource: FrameSource {
    /// 縮小処理を通るよう、処理解像度より大きい 1920x1080 で作る
    static let size = CGSize(width: 1920, height: 1080)

    private let background: CIImage
    private let label: CIImage
    /// 帯が左端から右端まで流れる秒数
    private let period: TimeInterval

    init(label text: String, color: CIColor, period: TimeInterval = 4) {
        let rect = CGRect(origin: .zero, size: Self.size)
        background = CIImage(color: color).cropped(to: rect)

        let generator = CIFilter.textImageGenerator()
        generator.text = text
        generator.fontSize = 240
        let raw = generator.outputImage ?? CIImage.empty()
        // 左上に寄せる（Core Image は原点が左下なので、y は上端から引いて求める）
        let margin: CGFloat = 60
        label = raw.transformed(by: CGAffineTransform(
            translationX: margin - raw.extent.minX,
            y: Self.size.height - margin - raw.extent.maxY
        ))
        self.period = period
    }

    func frame(at time: TimeInterval) -> CIImage? {
        let width = Self.size.width
        let progress = time.truncatingRemainder(dividingBy: period) / period
        let bar = CIImage(color: .white)
            .cropped(to: CGRect(x: width * progress, y: 0, width: 60, height: Self.size.height))
        return label
            .composited(over: bar)
            .composited(over: background)
    }
}
