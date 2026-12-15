import CoreImage
import CoreImage.CIFilterBuiltins

/// エフェクトの種類。パラメーターは 0〜1 に正規化した x・y・z の最大 3 つで、
/// x・y は XY パッド、z は Z スライダーで操作する。
enum EffectKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case colorControls
    case hueRotate
    case invert
    case monochrome
    case twoTone
    case blur
    case zoomBlur
    case pixellate
    case kaleidoscope
    case mirror

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .colorControls: "色調"
        case .hueRotate: "色相回転"
        case .invert: "反転"
        case .monochrome: "モノクロ"
        case .twoTone: "2 色化"
        case .blur: "ぼかし"
        case .zoomBlur: "ズームブラー"
        case .pixellate: "ピクセレート"
        case .kaleidoscope: "万華鏡"
        case .mirror: "ミラー"
        }
    }

    /// パラメーターの名前（x, y, z の順。使わないものは含めない）
    var parameterNames: [String] {
        switch self {
        case .colorControls: ["明るさ", "コントラスト", "彩度"]
        case .hueRotate: ["角度"]
        case .invert, .mirror: []
        case .monochrome: ["色", "強さ"]
        case .twoTone: ["暗い色", "明るい色"]
        case .blur: ["半径"]
        case .zoomBlur: ["中心 X", "中心 Y", "強さ"]
        case .pixellate: ["粗さ"]
        case .kaleidoscope: ["中心 X", "中心 Y", "分割数"]
        }
    }

    /// 追加したときのパラメーター（x, y, z）。色調は見た目が変わらない値から始める。
    var defaultParameters: EffectParameters {
        switch self {
        case .colorControls: EffectParameters(x: 0.5, y: 1.0 / 3.0, z: 0.5)
        case .hueRotate: EffectParameters(x: 0.25, y: 0.5, z: 0.5)
        case .monochrome: EffectParameters(x: 0.6, y: 1, z: 0.5)
        case .twoTone: EffectParameters(x: 0.7, y: 0.15, z: 0.5)
        case .blur: EffectParameters(x: 0.25, y: 0.5, z: 0.5)
        case .zoomBlur: EffectParameters(x: 0.5, y: 0.5, z: 0.3)
        case .pixellate: EffectParameters(x: 0.2, y: 0.5, z: 0.5)
        case .kaleidoscope: EffectParameters(x: 0.5, y: 0.5, z: 0.4)
        case .invert, .mirror: EffectParameters(x: 0.5, y: 0.5, z: 0.5)
        }
    }

    /// エフェクトをかける。戻り値は `image.extent` と同じ範囲に切り抜いてある。
    func apply(to image: CIImage, parameters p: EffectParameters) -> CIImage {
        let extent = image.extent
        guard !extent.isInfinite, !extent.isEmpty else { return image }
        let output: CIImage? = switch self {
        case .colorControls: colorControls(image, p)
        case .hueRotate: hueRotate(image, p)
        case .invert: invert(image)
        case .monochrome: monochrome(image, p)
        case .twoTone: twoTone(image, p)
        case .blur: blur(image, p)
        case .zoomBlur: zoomBlur(image, p)
        case .pixellate: pixellate(image, p)
        case .kaleidoscope: kaleidoscope(image, p)
        case .mirror: mirror(image)
        }
        return (output ?? image).cropped(to: extent)
    }

    // MARK: - 各エフェクト

    private func colorControls(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let filter = CIFilter.colorControls()
        filter.inputImage = image
        filter.brightness = Float(lerp(-0.5, 0.5, p.x))
        filter.contrast = Float(lerp(0.5, 2.0, p.y))
        filter.saturation = Float(lerp(0, 2, p.z))
        return filter.outputImage
    }

    private func hueRotate(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let filter = CIFilter.hueAdjust()
        filter.inputImage = image
        filter.angle = Float(p.x * 2 * .pi)
        return filter.outputImage
    }

    private func invert(_ image: CIImage) -> CIImage? {
        let filter = CIFilter.colorInvert()
        filter.inputImage = image
        return filter.outputImage
    }

    private func monochrome(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let filter = CIFilter.colorMonochrome()
        filter.inputImage = image
        filter.color = Self.color(hue: p.x)
        filter.intensity = Float(p.y)
        return filter.outputImage
    }

    private func twoTone(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let filter = CIFilter.falseColor()
        filter.inputImage = image
        filter.color0 = Self.color(hue: p.x, brightness: 0.35)
        filter.color1 = Self.color(hue: p.y, brightness: 1)
        return filter.outputImage
    }

    /// 端が透明にならないよう、外側を伸ばしてからぼかす
    private func blur(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let filter = CIFilter.gaussianBlur()
        filter.inputImage = image.clampedToExtent()
        filter.radius = Float(lerp(0, 40, p.x))
        return filter.outputImage
    }

    private func zoomBlur(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let filter = CIFilter.zoomBlur()
        filter.inputImage = image.clampedToExtent()
        filter.center = point(in: image.extent, x: p.x, y: p.y)
        filter.amount = Float(lerp(0, 60, p.z))
        return filter.outputImage
    }

    private func pixellate(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let filter = CIFilter.pixellate()
        filter.inputImage = image.clampedToExtent()
        filter.center = CGPoint(x: image.extent.midX, y: image.extent.midY)
        filter.scale = Float(lerp(4, 80, p.x))
        return filter.outputImage
    }

    private func kaleidoscope(_ image: CIImage, _ p: EffectParameters) -> CIImage? {
        let filter = CIFilter.kaleidoscope()
        filter.inputImage = image.clampedToExtent()
        filter.center = point(in: image.extent, x: p.x, y: p.y)
        filter.count = Int(lerp(2, 12, p.z).rounded())
        filter.angle = 0
        return filter.outputImage
    }

    /// 左半分を左右反転して右半分に重ね、左右対称にする
    private func mirror(_ image: CIImage) -> CIImage? {
        let extent = image.extent
        let left = image.cropped(to: CGRect(x: extent.minX, y: extent.minY, width: extent.width / 2, height: extent.height))
        let flipped = left.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 2 * extent.midX, ty: 0))
        return flipped.composited(over: left)
    }

    // MARK: - 計算

    private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }

    private func point(in extent: CGRect, x: Double, y: Double) -> CGPoint {
        CGPoint(x: extent.minX + extent.width * x, y: extent.minY + extent.height * y)
    }

    /// 色相（0〜1）から彩度の高い色を作る
    static func color(hue: Double, brightness: Double = 1) -> CIColor {
        let h = (hue - hue.rounded(.down)) * 6
        let c = brightness
        let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let (r, g, b): (Double, Double, Double) = switch Int(h) {
        case 0: (c, x, 0)
        case 1: (x, c, 0)
        case 2: (0, c, x)
        case 3: (0, x, c)
        case 4: (x, 0, c)
        default: (c, 0, x)
        }
        return CIColor(red: r, green: g, blue: b)
    }
}

/// 0〜1 に正規化したパラメーター
struct EffectParameters: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
    var z: Double

    init(x: Double, y: Double, z: Double) {
        self.x = Self.clamp(x)
        self.y = Self.clamp(y)
        self.z = Self.clamp(z)
    }

    static func clamp(_ v: Double) -> Double {
        guard v.isFinite else { return 0.5 }
        return min(max(v, 0), 1)
    }
}
