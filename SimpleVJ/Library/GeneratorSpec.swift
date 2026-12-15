import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import UIKit

/// その場で描く動画素材の図柄
enum GeneratorPattern: String, Codable, CaseIterable, Identifiable, Sendable {
    case gradient
    case tunnel
    case stripes
    case checker
    case starfield
    case noise
    case laser
    case strobe

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .gradient: "グラデーション"
        case .tunnel: "トンネル"
        case .stripes: "ストライプ"
        case .checker: "チェッカー"
        case .starfield: "スターフィールド"
        case .noise: "砂嵐"
        case .laser: "レーザー"
        case .strobe: "ストロボ"
        }
    }

    var systemImage: String {
        switch self {
        case .gradient: "square.fill.on.square.fill"
        case .tunnel: "circle.circle"
        case .stripes: "line.diagonal"
        case .checker: "checkerboard.rectangle"
        case .starfield: "sparkles"
        case .noise: "tv"
        case .laser: "light.beacon.max"
        case .strobe: "bolt.fill"
        }
    }

    /// サムネイルに使う時刻（ストロボは光っている瞬間にする）
    var thumbnailTime: TimeInterval {
        self == .strobe ? 0 : 1
    }

    /// 背景が黒い図柄。オーバーレイに載せると黒い部分を透明にして、光だけを重ねる
    var hasBlackBackground: Bool {
        self == .starfield || self == .laser || self == .strobe
    }

    /// 追加したときの設定
    var defaultSpec: GeneratorSpec {
        switch self {
        case .gradient: GeneratorSpec(pattern: self, primary: .rainbow, secondary: .pink)
        case .tunnel: GeneratorSpec(pattern: self, primary: .cyan, secondary: .black)
        case .stripes: GeneratorSpec(pattern: self, primary: .yellow, secondary: .black)
        case .checker: GeneratorSpec(pattern: self, primary: .white, secondary: .black)
        case .starfield: GeneratorSpec(pattern: self, primary: .white, secondary: .cyan)
        case .noise: GeneratorSpec(pattern: self, primary: .white, secondary: .black)
        case .laser: GeneratorSpec(pattern: self, primary: .pink, secondary: .cyan)
        case .strobe: GeneratorSpec(pattern: self, primary: .white, secondary: .black)
        }
    }
}

/// ジェネレーターの色。文字の素材と同じ 6 色に「虹」（時間とともに色相が回る）を足す
enum GeneratorColor: String, Codable, CaseIterable, Identifiable, Sendable {
    case white, black, red, yellow, cyan, pink, rainbow

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .rainbow: "虹"
        default: textColor?.displayName ?? ""
        }
    }

    private var textColor: TextColor? {
        switch self {
        case .white: .white
        case .black: .black
        case .red: .red
        case .yellow: .yellow
        case .cyan: .cyan
        case .pink: .pink
        case .rainbow: nil
        }
    }

    /// 虹は 1 周 12.5 秒。`offset` だけ色相をずらす（メインとサブを違う色にするため）
    func ciColor(time: TimeInterval, offset: Double = 0) -> CIColor {
        guard let textColor else {
            let hue = time * 0.08 + offset
            return EffectKind.color(hue: hue - hue.rounded(.down))
        }
        return CIColor(color: textColor.uiColor)
    }
}

/// ジェネレーターの素材の設定
struct GeneratorSpec: Codable, Hashable, Sendable {
    var pattern: GeneratorPattern
    var primary: GeneratorColor
    var secondary: GeneratorColor
    /// 動きの速さ（0〜1）
    var speed: Double = 0.5 {
        didSet { speed = min(max(speed, 0), 1) }
    }
    /// 拍の頭で動きを強めるか（BPM の時計がないときは時刻だけで動く）
    var beatSync: Bool = true
}

/// ジェネレーターの絵を描く。時刻と拍だけで絵が決まるので、つなぎ目がなく、フレームを飛ばしてもずれない
enum GeneratorRenderer {
    /// サムネイルや編集画面の見本を CGImage にするための描画先
    nonisolated(unsafe) static let context = CIContext(options: [.cacheIntermediates: false])

    /// `transparent` を true にすると、背景が黒い図柄の黒い部分を透明にする（オーバーレイ用）。
    /// 戻り値の extent は (0, 0, size)
    static func image(_ spec: GeneratorSpec, size: CGSize, time: TimeInterval, beat: Double?, transparent: Bool = false) -> CIImage {
        let rect = CGRect(origin: .zero, size: CGSize(width: size.width.rounded(), height: size.height.rounded()))
        let frame = Frame(
            rect: rect,
            time: max(time, 0),
            speed: 0.2 + 1.8 * min(max(spec.speed, 0), 1),
            beat: spec.beatSync ? beat : nil,
            primary: spec.primary.ciColor(time: max(time, 0)),
            secondary: spec.secondary.ciColor(time: max(time, 0), offset: 0.5)
        )
        let drawn: CIImage = switch spec.pattern {
        case .gradient: gradient(frame)
        case .tunnel: tunnel(frame)
        case .stripes: stripes(frame)
        case .checker: checker(frame)
        case .starfield: starfield(frame)
        case .noise: noise(frame, rawSpeed: spec.speed)
        case .laser: laser(frame)
        case .strobe: strobe(frame, rawSpeed: spec.speed)
        }
        let black = CIImage(color: .black).cropped(to: rect)
        let opaque = drawn.cropped(to: rect).composited(over: black)
        guard transparent, spec.pattern.hasBlackBackground else { return opaque }
        return blackToClear(opaque).cropped(to: rect)
    }

    static func cgImage(_ spec: GeneratorSpec, size: CGSize, time: TimeInterval, beat: Double? = nil) -> CGImage? {
        let image = image(spec, size: size, time: time, beat: beat)
        return context.createCGImage(image, from: image.extent)
    }

    // MARK: - 拍

    /// 拍ごとに 1 ずつ、拍の頭で素早く進んで止まる値（拍に合わせて「一段進む」動きに使う）
    static func beatStep(_ beat: Double) -> Double {
        let whole = beat.rounded(.down)
        let phase = beat - whole
        return whole + (1 - exp(-6 * phase)) / (1 - exp(-6))
    }

    /// 拍の頭で 1、拍の間に 0 へ戻る値
    static func beatPulse(_ beat: Double?) -> Double {
        beat.map { EffectKind.beatPulse(beat: $0, amount: 1, speed: 0.5) } ?? 0
    }

    // MARK: - 図柄

    struct Frame {
        let rect: CGRect
        let time: TimeInterval
        let speed: Double
        let beat: Double?
        let primary: CIColor
        let secondary: CIColor

        var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
        /// 720p を 1 としたときの大きさ（解像度が変わっても見た目をそろえる）
        var unit: CGFloat { rect.height / 720 }

        /// 時刻で進む量（1 秒に `rate` × 速さ）に、拍ごとに `perBeat` ずつ進む量を足したもの
        func progress(rate: Double, perBeat: Double) -> Double {
            time * speed * rate + (beat.map { GeneratorRenderer.beatStep($0) * perBeat } ?? 0)
        }
    }

    /// メインとサブの 2 色が横に流れ続ける
    private static func gradient(_ f: Frame) -> CIImage {
        let period = f.rect.width
        let half = period / 2
        let first = CIFilter.linearGradient()
        first.point0 = CGPoint(x: 0, y: 0)
        first.point1 = CGPoint(x: half, y: 0)
        first.color0 = f.primary
        first.color1 = f.secondary
        let second = CIFilter.linearGradient()
        second.point0 = CGPoint(x: half, y: 0)
        second.point1 = CGPoint(x: period, y: 0)
        second.color0 = f.secondary
        second.color1 = f.primary
        // 1 周期分（メイン → サブ → メイン）を作って横に敷き詰める
        let tile = (second.outputImage ?? .empty()).cropped(to: CGRect(x: half, y: 0, width: half, height: f.rect.height))
            .composited(over: (first.outputImage ?? .empty()).cropped(to: CGRect(x: 0, y: 0, width: half, height: f.rect.height)))
        let tiler = CIFilter.affineTile()
        tiler.inputImage = tile
        tiler.transform = .identity
        let shift = fraction(f.progress(rate: 0.12, perBeat: 0.25)) * period
        return (tiler.outputImage ?? tile).transformed(by: CGAffineTransform(translationX: shift, y: 0))
    }

    /// 中心から同心円が広がり続ける。拍に合わせると、拍ごとに輪が 1 つ広がる
    private static func tunnel(_ f: Frame) -> CIImage {
        let maxRadius = hypot(f.rect.width, f.rect.height) / 2
        let spacing = maxRadius / 8
        let progress = f.progress(rate: 0.5, perBeat: 1)
        let base = progress.rounded(.down)
        let phase = progress - base
        var image = CIImage.empty()
        // 外側の輪から順に重ねる。色は「何本目の輪か」で決め、周期が回っても色が入れ替わらないようにする
        for k in stride(from: 9, through: 0, by: -1) {
            let radius = (CGFloat(k) + CGFloat(phase)) * spacing
            guard radius > 0.5 else { continue }
            let parity = (k + Int(base)) % 2 == 0
            let disc = CIFilter.radialGradient()
            disc.center = f.center
            disc.radius0 = Float(max(radius - 1.5 * f.unit, 0))
            disc.radius1 = Float(radius)
            disc.color0 = parity ? f.primary : f.secondary
            disc.color1 = CIColor.clear
            image = (disc.outputImage ?? .empty()).cropped(to: f.rect).composited(over: image)
        }
        return image
    }

    /// 斜めの縞が流れる
    private static func stripes(_ f: Frame) -> CIImage {
        let width = f.rect.height / 10
        let filter = CIFilter.stripesGenerator()
        filter.center = CGPoint(x: fraction(f.progress(rate: 0.5, perBeat: 0.5)) * width * 2, y: 0)
        filter.color0 = f.primary
        filter.color1 = f.secondary
        filter.width = Float(width)
        filter.sharpness = 0.9
        return (filter.outputImage ?? .empty())
            .transformed(by: CGAffineTransform(rotationAngle: .pi / 4))
    }

    /// 市松模様が回りながら拡大・縮小する
    private static func checker(_ f: Frame) -> CIImage {
        let filter = CIFilter.checkerboardGenerator()
        filter.center = .zero
        filter.color0 = f.primary
        filter.color1 = f.secondary
        filter.width = Float(f.rect.height / 8)
        filter.sharpness = 1
        let angle = f.progress(rate: 0.15, perBeat: 0.125) * .pi / 2
        let scale = 1 + 0.35 * sin(f.time * f.speed * 0.8) + 0.25 * beatPulse(f.beat)
        let transform = CGAffineTransform(translationX: f.center.x, y: f.center.y)
            .rotated(by: angle)
            .scaledBy(x: scale, y: scale)
        return (filter.outputImage ?? .empty()).transformed(by: transform)
    }

    /// 星が奥から手前に飛んでくる。同じ星空を 3 段の大きさで重ね、拡大しながら入れ替えて終わりなく続ける
    private static func starfield(_ f: Frame) -> CIImage {
        // 乱数の画像から 0.4% の点だけを残して星にする
        let random = opaqueRandom()
        let k: CGFloat = 250
        let threshold = CIFilter.colorMatrix()
        threshold.inputImage = random
        threshold.rVector = CIVector(x: k, y: 0, z: 0, w: 0)
        threshold.gVector = CIVector(x: k, y: 0, z: 0, w: 0)
        threshold.bVector = CIVector(x: k, y: 0, z: 0, w: 0)
        threshold.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        threshold.biasVector = CIVector(x: -k * 0.996, y: -k * 0.996, z: -k * 0.996, w: 0)
        let clamp = CIFilter.colorClamp()
        clamp.inputImage = threshold.outputImage
        clamp.minComponents = CIVector(x: 0, y: 0, z: 0, w: 0)
        clamp.maxComponents = CIVector(x: 1, y: 1, z: 1, w: 1)
        let stars = clamp.outputImage ?? .empty()

        let z = fraction(f.progress(rate: 0.25, perBeat: 0.15))
        var sum = CIImage(color: .black).cropped(to: f.rect)
        for layer in 0..<3 {
            let level = Double(layer) + z
            let scale = 1.5 * f.unit * CGFloat(pow(2, level))
            // 小さいうちは薄く出てきて、大きくなりきる前に消える
            let alpha = CGFloat(sin(.pi * level / 3))
            let placed = stars.transformed(by: CGAffineTransform(translationX: f.center.x, y: f.center.y).scaledBy(x: scale, y: scale))
            let fade = CIFilter.colorMatrix()
            fade.inputImage = placed
            fade.rVector = CIVector(x: alpha, y: 0, z: 0, w: 0)
            fade.gVector = CIVector(x: 0, y: alpha, z: 0, w: 0)
            fade.bVector = CIVector(x: 0, y: 0, z: alpha, w: 0)
            let add = CIFilter.additionCompositing()
            add.inputImage = fade.outputImage?.cropped(to: f.rect)
            add.backgroundImage = sum
            sum = add.outputImage ?? sum
        }
        // 白黒の星空をメインの色で塗る
        let tint = CIFilter.colorMatrix()
        tint.inputImage = sum
        tint.rVector = CIVector(x: f.primary.red, y: 0, z: 0, w: 0)
        tint.gVector = CIVector(x: 0, y: f.primary.green, z: 0, w: 0)
        tint.bVector = CIVector(x: 0, y: 0, z: f.primary.blue, w: 0)
        // 拍の頭で流れる線を伸ばし、飛んでくる感じを強める
        let streak = CIFilter.zoomBlur()
        streak.inputImage = (tint.outputImage ?? sum).clampedToExtent()
        streak.center = f.center
        streak.amount = Float((4 + 30 * beatPulse(f.beat)) * f.unit)
        return (streak.outputImage ?? sum).cropped(to: f.rect)
    }

    /// テレビの砂嵐。1 秒に 8〜48 回、模様が入れ替わる
    private static func noise(_ f: Frame, rawSpeed: Double) -> CIImage {
        let ticksPerSecond = 8 + 40 * min(max(rawSpeed, 0), 1)
        let tick = Int((f.time * ticksPerSecond).rounded(.down))
        let offset = CGPoint(
            x: EffectKind.noise(band: 1, tick: tick, salt: 3) * 4000,
            y: EffectKind.noise(band: 2, tick: tick, salt: 4) * 4000
        )
        let random = opaqueRandom()
            .transformed(by: CGAffineTransform(translationX: -offset.x, y: -offset.y))
            .samplingNearest()
            .transformed(by: CGAffineTransform(scaleX: 2 * f.unit, y: 2 * f.unit))
        // 赤のチャンネルだけを使って白黒にし、サブ（暗い側）〜メイン（明るい側）の 2 色に置き換える
        let gray = CIFilter.colorMatrix()
        gray.inputImage = random
        gray.rVector = CIVector(x: 1, y: 0, z: 0, w: 0)
        gray.gVector = CIVector(x: 1, y: 0, z: 0, w: 0)
        gray.bVector = CIVector(x: 1, y: 0, z: 0, w: 0)
        gray.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        let colored = CIFilter.falseColor()
        colored.inputImage = gray.outputImage
        colored.color0 = f.secondary
        colored.color1 = f.primary
        var image = colored.outputImage ?? random
        if f.beat != nil {
            // 拍に合わせると、拍の頭で明るく、拍の間は少し暗くなる
            let level = CGFloat(0.55 + 0.45 * beatPulse(f.beat))
            let pump = CIFilter.colorMatrix()
            pump.inputImage = image
            pump.rVector = CIVector(x: level, y: 0, z: 0, w: 0)
            pump.gVector = CIVector(x: 0, y: level, z: 0, w: 0)
            pump.bVector = CIVector(x: 0, y: 0, z: level, w: 0)
            image = pump.outputImage ?? image
        }
        return image.cropped(to: f.rect)
    }

    /// 画面の下の真ん中から、8 本の光の線が扇形に広がって揺れる
    private static func laser(_ f: Frame) -> CIImage {
        let origin = CGPoint(x: f.rect.midX, y: f.rect.minY)
        let length = hypot(f.rect.width, f.rect.height) * 1.2
        let pulse = beatPulse(f.beat)
        let thickness = (3 + 4 * pulse) * f.unit
        var sum = CIImage(color: .black).cropped(to: f.rect)
        let count = 8
        for i in 0..<count {
            let spread = (Double(i) - Double(count - 1) / 2) / (Double(count - 1) / 2)
            let sway = sin(f.time * f.speed * 0.9 + Double(i) * 0.7) * .pi / 10
            let angle = .pi / 2 + spread * .pi / 3 + sway
            let color = i.isMultiple(of: 2) ? f.primary : f.secondary
            // 細い芯と、太く薄い光のにじみを重ねる
            let core = CIImage(color: color).cropped(to: CGRect(x: 0, y: -thickness / 2, width: length, height: thickness))
            let glowColor = CIColor(red: color.red * 0.3, green: color.green * 0.3, blue: color.blue * 0.3)
            let glow = CIImage(color: glowColor).cropped(to: CGRect(x: 0, y: -thickness * 2.5, width: length, height: thickness * 5))
            let beam = core.composited(over: glow)
                .transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y).rotated(by: angle))
            let add = CIFilter.additionCompositing()
            add.inputImage = beam.cropped(to: f.rect)
            add.backgroundImage = sum
            sum = add.outputImage ?? sum
        }
        return sum
    }

    /// 拍に合わせて光り、合間は黒。拍がないときは 1 秒に 1〜10 回点滅する
    private static func strobe(_ f: Frame, rawSpeed: Double) -> CIImage {
        let level: Double
        if let beat = f.beat {
            level = EffectKind.beatPulse(beat: beat, amount: 1, speed: rawSpeed)
        } else {
            let rate = 1 + 9 * min(max(rawSpeed, 0), 1)
            level = fraction(f.time * rate) < 0.25 ? 1 : 0
        }
        let c = f.primary
        return CIImage(color: CIColor(red: c.red * level, green: c.green * level, blue: c.blue * level)).cropped(to: f.rect)
    }

    // MARK: - 計算

    /// 乱数の画像（4096 × 4096）。乱数の画像は不透明度も乱数なので、そのまま色を変えると
    /// 不透明度で割られて明るい点だらけになる。不透明度を 1 にしてから使う
    private static func opaqueRandom() -> CIImage {
        (CIFilter.randomGenerator().outputImage ?? .empty())
            .cropped(to: CGRect(x: -2048, y: -2048, width: 4096, height: 4096))
            .settingAlphaOne(in: CGRect(x: -2048, y: -2048, width: 4096, height: 4096))
    }

    private static func fraction(_ value: Double) -> Double {
        value - value.rounded(.down)
    }

    /// 黒い部分を透明にする。不透明度は R・G・B の一番大きい値にし、色は光を足したように重なる値にする
    static func blackToClear(_ image: CIImage) -> CIImage {
        let brightest = CIFilter.maximumComponent()
        brightest.inputImage = image
        let alpha = CIFilter.maskToAlpha()
        alpha.inputImage = brightest.outputImage
        let blend = CIFilter.blendWithAlphaMask()
        blend.inputImage = image
        blend.backgroundImage = CIImage.clear.cropped(to: image.extent)
        blend.maskImage = alpha.outputImage
        // 合成すると色に不透明度が掛かって暗くなるので、元の色に戻す（どのチャンネルも不透明度以下なので正しい値のまま）
        return (blend.outputImage ?? image).unpremultiplyingAlpha()
    }
}

/// デッキに読み込んだジェネレーター。毎フレーム、処理解像度で描く
struct GeneratorSource: FrameSource {
    let spec: GeneratorSpec
    let size: CGSize
    let transparent: Bool

    static func open(_ spec: GeneratorSpec, maxLongSide: CGFloat, transparent: Bool = false) -> GeneratorSource {
        GeneratorSource(spec: spec, size: CGSize(width: maxLongSide.rounded(), height: (maxLongSide * 9 / 16).rounded()), transparent: transparent)
    }

    func frame(at time: TimeInterval) -> CIImage? {
        frame(at: time, beat: nil)
    }

    func frame(at time: TimeInterval, beat: Double?) -> CIImage? {
        GeneratorRenderer.image(spec, size: size, time: time, beat: beat, transparent: transparent)
    }
}

enum GeneratorSourceError: Error {
    case missingSpec
}
