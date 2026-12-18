import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// 拍で動くエフェクト 6 種類（揺れ・震え・スライド・分割・伸び縮み・回転ズーム）の中身。
/// BPM の時計がないときは何もしない。戻り値は呼び出し元（EffectKind.apply）が元の範囲に切り抜く。
/// 画面の外に出た所は、端の色を伸ばして埋める（オーバーレイでは端が透明なので、透明のまま）
extension EffectKind {
    /// 拍の頭で、拍ごとに違う向きへ揺れて戻る（X: 量、Y: 戻る速さ）
    func quake(_ image: CIImage, _ p: EffectParameters, beat: Double?) -> CIImage? {
        guard let beat else { return image }
        let extent = image.extent
        let strength = Self.beatPulse(beat: beat, amount: p.x, speed: p.y)
        guard strength > 0.001 else { return image }
        let index = beat.rounded(.down)
        let angle = Self.beatRandom(index) * 2 * .pi
        let phase = beat - index
        // 戻るまでに 3 回ほど行き来する
        let swing = cos(phase * 2 * .pi * 3)
        let distance = strength * swing * 0.08 * min(extent.width, extent.height)
        return shifted(image, dx: distance * cos(angle), dy: distance * sin(angle))
    }

    /// 拍に合わせて小刻みに震える（X: 量、Y: 向き 横 / 縦 / 円、Z: 細かさ 1 拍に 4・8・16 回）
    func tremor(_ image: CIImage, _ p: EffectParameters, beat: Double?) -> CIImage? {
        guard let beat else { return image }
        let extent = image.extent
        let amplitude = min(max(p.x, 0), 1) * 0.03 * min(extent.width, extent.height)
        guard amplitude > 0.01 else { return image }
        let times = Double(Self.choice([4, 8, 16], p.z))
        let angle = 2 * .pi * times * beat
        switch Self.choice([0, 1, 2], p.y) {
        case 0: return shifted(image, dx: amplitude * sin(angle), dy: 0)
        case 1: return shifted(image, dx: 0, dy: amplitude * sin(angle))
        default: return shifted(image, dx: amplitude * cos(angle), dy: amplitude * sin(angle))
        }
    }

    /// 拍ごとに画面が 1/4 ずつずれ、はみ出した分が反対側から出てくる
    /// （X: 何拍ごとか 1 / 2 / 4、Y: 向き 横 / 縦、Z: 動く速さ 0 でパッと・1 でなめらか）
    func slide(_ image: CIImage, _ p: EffectParameters, beat: Double?) -> CIImage? {
        guard let beat else { return image }
        let extent = image.extent
        let length = Double(Self.choice([1, 2, 4], p.x))
        let position = beat / length
        let index = position.rounded(.down)
        let phase = position - index
        let duration = max(min(max(p.z, 0), 1), 0.001)
        let t = min(phase / duration, 1)
        let eased = t * t * (3 - 2 * t)
        let progress = (index + eased) * 0.25
        let horizontal = Self.choice([0, 1], p.y) == 0
        let span = horizontal ? extent.width : extent.height
        let offset = (progress - progress.rounded(.down)) * span
        let first = horizontal ? shifted(image, dx: offset, dy: 0, fill: false) : shifted(image, dx: 0, dy: offset, fill: false)
        let second = horizontal ? shifted(image, dx: offset - span, dy: 0, fill: false) : shifted(image, dx: 0, dy: offset - span, fill: false)
        return first.composited(over: second)
    }

    /// 拍ごとに 1 → 2×2 → 3×3 … と画面が分かれ、いちばん細かくなったら 1 に戻る
    /// （X: 何拍ごとか 1 / 2 / 4、Y: いちばん細かい分け方 2×2・3×3・4×4）
    func splitter(_ image: CIImage, _ p: EffectParameters, beat: Double?) -> CIImage? {
        guard let beat else { return image }
        let length = Double(Self.choice([1, 2, 4], p.x))
        let finest = Self.choice([2, 3, 4], p.y)
        let count = Self.splitCount(beat: beat, length: length, finest: finest)
        guard count > 1 else { return image }
        let extent = image.extent
        let tile = image
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: 1 / CGFloat(count), y: 1 / CGFloat(count)))
        let filter = CIFilter.affineTile()
        filter.inputImage = tile
        filter.transform = .identity
        return filter.outputImage?.transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
    }

    /// 分割の数（1 辺に何枚並べるか）。1, 2, …, finest をくり返す
    static func splitCount(beat: Double, length: Double, finest: Int) -> Int {
        let index = Int((beat / length).rounded(.down))
        return ((index % finest) + finest) % finest + 1
    }

    /// 拍の頭で縦か横に伸びて戻る（X: 量、Y: 戻る速さ、Z: 向き 横 / 縦 / 拍ごとに交互）
    func stretch(_ image: CIImage, _ p: EffectParameters, beat: Double?) -> CIImage? {
        guard let beat else { return image }
        let strength = Self.beatPulse(beat: beat, amount: p.x, speed: p.y)
        guard strength > 0.001 else { return image }
        let scale = 1 + strength * 0.6
        let direction = Self.choice([0, 1, 2], p.z)
        let horizontal = direction == 2 ? Int(beat.rounded(.down)).isMultiple(of: 2) : direction == 0
        let extent = image.extent
        let transform = CGAffineTransform(translationX: -extent.midX, y: -extent.midY)
            .concatenating(CGAffineTransform(scaleX: horizontal ? scale : 1, y: horizontal ? 1 : scale))
            .concatenating(CGAffineTransform(translationX: extent.midX, y: extent.midY))
        return image.clampedToExtent().transformed(by: transform)
    }

    /// 拍の頭で回りながら大きくなって戻る。回る向きは拍ごとに入れ替える（X: 回る量、Y: 大きくなる量、Z: 戻る速さ）
    func rotationZoom(_ image: CIImage, _ p: EffectParameters, beat: Double?) -> CIImage? {
        guard let beat else { return image }
        let strength = Self.beatPulse(beat: beat, amount: 1, speed: p.z)
        guard strength > 0.001 else { return image }
        let sign: Double = Int(beat.rounded(.down)).isMultiple(of: 2) ? 1 : -1
        let angle = sign * min(max(p.x, 0), 1) * (.pi / 4) * strength
        let scale = 1 + min(max(p.y, 0), 1) * 0.6 * strength
        let extent = image.extent
        let transform = CGAffineTransform(translationX: -extent.midX, y: -extent.midY)
            .concatenating(CGAffineTransform(rotationAngle: angle))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: extent.midX, y: extent.midY))
        return image.clampedToExtent().transformed(by: transform)
    }

    // MARK: - 計算

    /// 画像をずらす。`fill` が true なら、空いた所を端の色を伸ばして埋める
    private func shifted(_ image: CIImage, dx: Double, dy: Double, fill: Bool = true) -> CIImage {
        let source = fill ? image.clampedToExtent() : image
        return source.transformed(by: CGAffineTransform(translationX: dx, y: dy))
    }

    /// 0〜1 の値を、選べるもののどれかに割り当てる
    static func choice<T>(_ choices: [T], _ value: Double) -> T {
        let index = min(Int(min(max(value, 0), 1) * Double(choices.count)), choices.count - 1)
        return choices[index]
    }

    /// 拍の番号から決まる 0〜1 の値（同じ拍なら同じ値）
    static func beatRandom(_ index: Double) -> Double {
        let hashed = sin(index * 12.9898 + 78.233) * 43758.5453
        return hashed - hashed.rounded(.down)
    }
}
