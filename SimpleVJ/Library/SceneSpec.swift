import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

// MARK: - 設定

/// シーンの層に置く図形
enum SceneShape: String, Codable, CaseIterable, Sendable {
    case circle, ring, line, triangle, square, hexagon, star, dot
}

/// 図形の並べ方
enum SceneArrangement: String, Codable, CaseIterable, Sendable {
    /// すべて中央に重ね、少しずつ向きを変える（線なら放射状になる）
    case center
    /// 中心を囲む輪
    case ring
    /// 画面いっぱいの格子
    case grid
    /// 画面にばらまく
    case scatter
    /// 横一列
    case row
}

/// 層全体が流れる向き
enum SceneFlow: String, Codable, CaseIterable, Sendable {
    case none, up, down, left, right
}

/// 背景の描き方
enum SceneBackground: String, Codable, CaseIterable, Sendable {
    case solid
    case gradient
    /// 透明（オーバーレイで映像に重ねる）
    case none
}

/// シーンの 1 層。同じ図形を `count` 個並べて動かす
struct SceneLayer: Codable, Hashable, Sendable {
    /// 1 層に置ける数
    static let countRange = 1...30

    var shape: SceneShape
    var arrangement: SceneArrangement
    var count: Int
    /// 大きさ（0〜1。画面の高さの 3〜53%）
    var size: Double
    var color: GeneratorColor
    /// 不透明度（0〜1）
    var opacity: Double
    /// 光を足すように重ねるか
    var additive: Bool
    /// 回転の速さと向き（-1〜1。マイナスは逆回り）
    var rotation: Double
    var flow: SceneFlow
    /// 流れる速さ（0〜1）
    var flowSpeed: Double
    /// ゆっくり伸び縮みする量（0〜1）
    var breathe: Double
    /// 拍の頭で弾む
    var beatBounce: Bool
    /// 拍の頭で光る
    var beatFlash: Bool
}

/// 言葉から作る動く素材「シーン」の設定。背景 1 つと、図形の層 1〜4 枚
struct SceneSpec: Codable, Hashable, Sendable {
    static let maxLayers = 4
    /// 全部の層を合わせて置ける図形の数（重さと見やすさの上限）。
    /// 実機（iPad Air M3）で 60 個だと 1 フレーム平均 12〜13 ms かかり、ほかの素材と合わせると 60 fps に収まらないので 40 個にした
    static let maxTotalCount = 40

    var name: String
    var background: SceneBackground
    var backgroundColor: GeneratorColor
    var backgroundColor2: GeneratorColor
    var layers: [SceneLayer]

    /// 範囲の外の値を収め、層の数と図形の合計を上限までにした設定
    func normalized() -> SceneSpec {
        var result = self
        result.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        if result.name.isEmpty { result.name = "シーン" }
        var used = 0
        var layers: [SceneLayer] = []
        for var layer in self.layers.prefix(Self.maxLayers) {
            // 後ろの層にも最低 1 個は残るよう、残りの層の分を空けておく
            let reserved = min(self.layers.count, Self.maxLayers) - layers.count - 1
            let available = max(Self.maxTotalCount - used - reserved, 1)
            layer.count = min(max(layer.count, SceneLayer.countRange.lowerBound), SceneLayer.countRange.upperBound, available)
            layer.size = Self.clamp(layer.size, 0, 1)
            layer.opacity = Self.clamp(layer.opacity, 0.1, 1)
            layer.rotation = Self.clamp(layer.rotation, -1, 1)
            layer.flowSpeed = Self.clamp(layer.flowSpeed, 0, 1)
            layer.breathe = Self.clamp(layer.breathe, 0, 1)
            used += layer.count
            layers.append(layer)
        }
        if layers.isEmpty { layers = Self.sample.layers }
        result.layers = layers
        return result
    }

    private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        value.isFinite ? min(max(value, low), high) : (low + high) / 2
    }

    /// 見本（テストや、言語モデルが使えないときの初期値）
    static let sample = SceneSpec(
        name: "ネオンの輪",
        background: .gradient,
        backgroundColor: .black,
        backgroundColor2: .black,
        layers: [
            SceneLayer(shape: .ring, arrangement: .center, count: 6, size: 0.6, color: .cyan, opacity: 0.8, additive: true,
                       rotation: 0.2, flow: .none, flowSpeed: 0, breathe: 0.6, beatBounce: true, beatFlash: false),
            SceneLayer(shape: .dot, arrangement: .scatter, count: 30, size: 0.2, color: .pink, opacity: 1, additive: true,
                       rotation: 0, flow: .up, flowSpeed: 0.3, breathe: 0, beatBounce: false, beatFlash: true),
        ]
    )
}

// MARK: - 描画

/// シーンを描く。時刻と拍だけで絵が決まるので、つなぎ目がなく、フレームを飛ばしてもずれない
enum SceneRenderer {
    /// 図形の画像の大きさ（白い図形、まわりは透明）
    static let spriteSize: CGFloat = 256

    /// 図形の画像。最初に 1 回だけ描いておき、毎フレームは位置・回転・大きさ・色を変えて重ねる
    static let sprites: [SceneShape: CIImage] = {
        var result: [SceneShape: CIImage] = [:]
        for shape in SceneShape.allCases {
            if let image = drawSprite(shape) { result[shape] = CIImage(cgImage: image) }
        }
        return result
    }()

    /// `size` の大きさの絵を返す（extent は (0, 0, size)）。背景が「なし」なら図形の外は透明
    static func image(_ spec: SceneSpec, size: CGSize, time: TimeInterval, beat: Double?) -> CIImage {
        let rect = CGRect(origin: .zero, size: CGSize(width: size.width.rounded(), height: size.height.rounded()))
        let t = max(time, 0)
        var canvas = background(spec, rect: rect, time: t)
        for (index, layer) in spec.layers.enumerated() {
            canvas = draw(layer, index: index, onto: canvas, rect: rect, time: t, beat: beat)
        }
        return canvas.cropped(to: rect)
    }

    static func cgImage(_ spec: SceneSpec, size: CGSize, time: TimeInterval, beat: Double? = nil) -> CGImage? {
        let image = image(spec, size: size, time: time, beat: beat)
        // 背景なしのシーンも、サムネイルや見本では黒の上に見せる
        let opaque = image.composited(over: CIImage(color: .black).cropped(to: image.extent))
        return GeneratorRenderer.context.createCGImage(opaque, from: opaque.extent)
    }

    private static func background(_ spec: SceneSpec, rect: CGRect, time: TimeInterval) -> CIImage {
        let c1 = spec.backgroundColor.ciColor(time: time)
        let c2 = spec.backgroundColor2.ciColor(time: time, offset: 0.5)
        switch spec.background {
        case .solid:
            return CIImage(color: c1).cropped(to: rect)
        case .gradient:
            let filter = CIFilter.linearGradient()
            filter.point0 = CGPoint(x: rect.midX, y: rect.maxY)
            filter.point1 = CGPoint(x: rect.midX, y: rect.minY)
            filter.color0 = c1
            filter.color1 = c2
            return (filter.outputImage ?? CIImage(color: c1)).cropped(to: rect)
        case .none:
            return CIImage.clear.cropped(to: rect)
        }
    }

    /// 1 枚の層を描き足す
    private static func draw(_ layer: SceneLayer, index: Int, onto canvas: CIImage, rect: CGRect, time t: TimeInterval, beat: Double?) -> CIImage {
        guard let sprite = sprites[layer.shape], layer.count > 0 else { return canvas }
        let pulse = GeneratorRenderer.beatPulse(beat)
        let height = rect.height
        let color = layer.color.ciColor(time: t, offset: Double(index) * 0.25)
        let flash = layer.beatFlash && beat != nil ? 0.25 + 0.75 * pulse : 1
        let tinted = tint(sprite, color: color, opacity: layer.opacity * flash)

        let positions = basePositions(layer, index: index, rect: rect, time: t)
        var shapeSize = height * CGFloat(0.03 + 0.5 * layer.size)
        if layer.shape == .dot { shapeSize *= 0.35 }
        if layer.arrangement == .grid, let cell = gridCell(count: layer.count, rect: rect) {
            shapeSize = min(shapeSize, min(cell.width, cell.height) * 0.95)
        }
        let flowOffset = flowOffset(layer, height: height, time: t)
        let spin = layer.rotation * t * .pi

        var placedCopies: [(position: CGPoint, image: CIImage)] = []
        for (i, base) in positions.enumerated() {
            var scale = 1 + 0.35 * layer.breathe * sin(t * 1.6 + Double(i) * 0.6)
            if layer.beatBounce, beat != nil { scale *= 1 + 0.45 * pulse }
            let pixelSize = shapeSize * CGFloat(scale)
            let angle: Double = switch layer.arrangement {
            case .center: spin + Double(i) * 2 * .pi / Double(layer.count)
            case .ring: spin + ringAngle(i, count: layer.count, layer: layer, time: t)
            default: spin + Double(i) * 0.3
            }
            let position = wrap(CGPoint(x: base.x + flowOffset.x, y: base.y + flowOffset.y), in: rect, margin: pixelSize)
            let transform = CGAffineTransform(translationX: position.x, y: position.y)
                .rotated(by: angle)
                .scaledBy(x: pixelSize / spriteSize, y: pixelSize / spriteSize)
                .translatedBy(x: -spriteSize / 2, y: -spriteSize / 2)
            placedCopies.append((position, tinted.transformed(by: transform)))
        }
        // 画面全体に 1 個ずつ重ねると、重ねるたびに画面全体を計算し直して重い（60 個で 60 回分）。
        // 近くの図形どうしを先に 2 つずつまとめると、まとめた範囲だけの計算で済む（画面全体は 6 回分ほど）
        let sorted = placedCopies.sorted { ($0.position.x, $0.position.y) < ($1.position.x, $1.position.y) }.map(\.image)
        guard let shapes = combine(sorted, additive: layer.additive) else { return canvas }
        return blend(shapes, over: canvas, additive: layer.additive).cropped(to: rect)
    }

    /// 画像を 2 つずつまとめて 1 枚にする（並びが近いものどうしを先にまとめる）
    static func combine(_ images: [CIImage], additive: Bool) -> CIImage? {
        var level = images
        guard !level.isEmpty else { return nil }
        while level.count > 1 {
            var next: [CIImage] = []
            next.reserveCapacity((level.count + 1) / 2)
            var index = 0
            while index < level.count {
                if index + 1 < level.count {
                    next.append(blend(level[index + 1], over: level[index], additive: additive))
                } else {
                    next.append(level[index])
                }
                index += 2
            }
            level = next
        }
        return level[0]
    }

    private static func blend(_ top: CIImage, over bottom: CIImage, additive: Bool) -> CIImage {
        guard additive else { return top.composited(over: bottom) }
        let add = CIFilter.additionCompositing()
        add.inputImage = top
        add.backgroundImage = bottom
        return add.outputImage ?? top.composited(over: bottom)
    }

    /// 並べ方ごとの、流れる前の位置
    static func basePositions(_ layer: SceneLayer, index: Int, rect: CGRect, time: TimeInterval) -> [CGPoint] {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let count = layer.count
        switch layer.arrangement {
        case .center:
            return Array(repeating: center, count: count)
        case .ring:
            let radius = rect.height * 0.32
            return (0..<count).map { i in
                let angle = ringAngle(i, count: count, layer: layer, time: time)
                return CGPoint(x: center.x + radius * CGFloat(cos(angle)), y: center.y + radius * CGFloat(sin(angle)))
            }
        case .grid:
            guard let cell = gridCell(count: count, rect: rect) else { return [] }
            let columns = max(Int((rect.width / cell.width).rounded()), 1)
            return (0..<count).map { i in
                CGPoint(x: rect.minX + (CGFloat(i % columns) + 0.5) * cell.width, y: rect.minY + (CGFloat(i / columns) + 0.5) * cell.height)
            }
        case .scatter:
            return (0..<count).map { i in
                CGPoint(
                    x: rect.minX + rect.width * EffectKind.noise(band: i, tick: index, salt: 11),
                    y: rect.minY + rect.height * EffectKind.noise(band: i, tick: index, salt: 12)
                )
            }
        case .row:
            return (0..<count).map { i in
                CGPoint(x: rect.minX + (CGFloat(i) + 0.5) * rect.width / CGFloat(count), y: center.y)
            }
        }
    }

    /// 輪に並べたときの角度。回転の半分の速さで輪ごと回る
    private static func ringAngle(_ i: Int, count: Int, layer: SceneLayer, time: TimeInterval) -> Double {
        Double(i) * 2 * .pi / Double(max(count, 1)) + layer.rotation * time * .pi * 0.5
    }

    /// 格子の 1 マスの大きさ（16:9 の画面に近い縦横の数で並べる）
    private static func gridCell(count: Int, rect: CGRect) -> CGSize? {
        guard count > 0 else { return nil }
        let columns = max(Int(ceil(sqrt(Double(count) * Double(rect.width / rect.height)))), 1)
        let rows = max(Int(ceil(Double(count) / Double(columns))), 1)
        return CGSize(width: rect.width / CGFloat(columns), height: rect.height / CGFloat(rows))
    }

    private static func flowOffset(_ layer: SceneLayer, height: CGFloat, time: TimeInterval) -> CGPoint {
        let distance = height * CGFloat(0.6 * layer.flowSpeed * time)
        return switch layer.flow {
        case .none: .zero
        case .up: CGPoint(x: 0, y: distance)
        case .down: CGPoint(x: 0, y: -distance)
        case .left: CGPoint(x: -distance, y: 0)
        case .right: CGPoint(x: distance, y: 0)
        }
    }

    /// 画面の外に出た図形を、反対側から戻す
    static func wrap(_ point: CGPoint, in rect: CGRect, margin: CGFloat) -> CGPoint {
        func wrap(_ value: CGFloat, _ low: CGFloat, _ length: CGFloat) -> CGFloat {
            let span = length + margin * 2
            guard span > 0 else { return value }
            var offset = (value - low + margin).truncatingRemainder(dividingBy: span)
            if offset < 0 { offset += span }
            return low - margin + offset
        }
        return CGPoint(x: wrap(point.x, rect.minX, rect.width), y: wrap(point.y, rect.minY, rect.height))
    }

    /// 白い図形を、指定の色と不透明度にする
    private static func tint(_ sprite: CIImage, color: CIColor, opacity: Double) -> CIImage {
        let filter = CIFilter.colorMatrix()
        filter.inputImage = sprite
        filter.rVector = CIVector(x: color.red, y: 0, z: 0, w: 0)
        filter.gVector = CIVector(x: 0, y: color.green, z: 0, w: 0)
        filter.bVector = CIVector(x: 0, y: 0, z: color.blue, w: 0)
        filter.aVector = CIVector(x: 0, y: 0, z: 0, w: CGFloat(opacity))
        return filter.outputImage ?? sprite
    }

    /// 図形を 1 つ、白で描く
    private static func drawSprite(_ shape: SceneShape) -> CGImage? {
        let size = Int(spriteSize)
        guard let context = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let s = spriteSize
        let center = CGPoint(x: s / 2, y: s / 2)
        let radius = s * 0.46
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        switch shape {
        case .circle:
            context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        case .ring:
            context.setLineWidth(s * 0.06)
            context.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        case .line:
            context.fill(CGRect(x: s * 0.02, y: center.y - s * 0.02, width: s * 0.96, height: s * 0.04))
        case .triangle:
            context.addPath(polygon(sides: 3, center: center, radius: radius))
            context.fillPath()
        case .square:
            context.addPath(polygon(sides: 4, center: center, radius: radius, rotation: .pi / 4))
            context.fillPath()
        case .hexagon:
            context.addPath(polygon(sides: 6, center: center, radius: radius))
            context.fillPath()
        case .star:
            context.addPath(star(center: center, outer: radius, inner: radius * 0.42))
            context.fillPath()
        case .dot:
            // ふちがぼやけた光の粒
            let colors = [CGColor(red: 1, green: 1, blue: 1, alpha: 1), CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) {
                context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
            }
        }
        return context.makeImage()
    }

    private static func polygon(sides: Int, center: CGPoint, radius: CGFloat, rotation: CGFloat = .pi / 2) -> CGPath {
        let path = CGMutablePath()
        for i in 0..<sides {
            let angle = rotation + CGFloat(i) * 2 * .pi / CGFloat(sides)
            let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
            i == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        path.closeSubpath()
        return path
    }

    private static func star(center: CGPoint, outer: CGFloat, inner: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for i in 0..<10 {
            let radius = i.isMultiple(of: 2) ? outer : inner
            let angle = .pi / 2 + CGFloat(i) * .pi / 5
            let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
            i == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        path.closeSubpath()
        return path
    }
}

/// デッキに読み込んだシーン。毎フレーム、処理解像度で描く
struct SceneSource: FrameSource {
    let spec: SceneSpec
    let size: CGSize

    static func open(_ spec: SceneSpec, maxLongSide: CGFloat) -> SceneSource {
        SceneSource(spec: spec.normalized(), size: CGSize(width: maxLongSide.rounded(), height: (maxLongSide * 9 / 16).rounded()))
    }

    func frame(at time: TimeInterval) -> CIImage? {
        frame(at: time, beat: nil)
    }

    func frame(at time: TimeInterval, beat: Double?) -> CIImage? {
        SceneRenderer.image(spec, size: size, time: time, beat: beat)
    }
}

enum SceneSourceError: Error {
    case missingSpec
}
