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
    case bpmBump
    case bpmStrobe
    case logoBounce
    // 2 回目に足したもの（中身は EffectKind+More.swift）
    case posterize
    case thermal
    case xRay
    case comic
    case vignette
    case bloom
    case motionBlur
    case twirl
    case bulge
    case crystallize
    case halftone
    case triangleKaleidoscope
    case edges
    case rgbSplit
    case blockNoise
    case bpmFlash
    case bpmZoom
    case quake
    case tremor
    case slide
    case splitter
    case stretch
    case rotationZoom

    var id: String { rawValue }

    /// 拍に合わせて動くエフェクトか
    var isBeatSynced: Bool {
        [.bpmBump, .bpmStrobe, .bpmFlash, .bpmZoom, .quake, .tremor, .slide, .splitter, .stretch, .rotationZoom].contains(self)
    }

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
        case .bpmBump: "BPM バンプ"
        case .bpmStrobe: "BPM ストロボ"
        case .logoBounce: "ロゴバウンス"
        case .posterize: "ポスタリゼーション"
        case .thermal: "サーマル"
        case .xRay: "X 線"
        case .comic: "コミック"
        case .vignette: "ビネット"
        case .bloom: "ブルーム"
        case .motionBlur: "モーションブラー"
        case .twirl: "ツイスト"
        case .bulge: "膨らみ"
        case .crystallize: "クリスタライズ"
        case .halftone: "ハーフトーン"
        case .triangleKaleidoscope: "三角万華鏡"
        case .edges: "エッジ"
        case .rgbSplit: "RGB ずらし"
        case .blockNoise: "ブロックノイズ"
        case .bpmFlash: "BPM フラッシュ"
        case .bpmZoom: "BPM ズーム"
        case .quake: "揺れ"
        case .tremor: "震え"
        case .slide: "スライド"
        case .splitter: "分割"
        case .stretch: "伸び縮み"
        case .rotationZoom: "回転ズーム"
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
        case .bpmBump: ["量", "戻る速さ"]
        case .bpmStrobe: ["何拍ごとか（1 / 2 / 4）"]
        case .logoBounce: ["大きさ（動画・画像）", "速さ", "色の変化"]
        case .posterize: ["色の段階"]
        case .thermal, .xRay, .comic: []
        case .vignette: ["強さ", "明るい範囲"]
        case .bloom: ["半径", "強さ"]
        case .motionBlur: ["半径", "向き"]
        case .twirl: ["中心 X", "中心 Y", "ねじる強さ"]
        case .bulge: ["中心 X", "中心 Y", "膨らみ"]
        case .crystallize: ["大きさ"]
        case .halftone: ["網点の大きさ", "角度"]
        case .triangleKaleidoscope: ["中心 X", "中心 Y", "三角形の大きさ"]
        case .edges: ["強さ"]
        case .rgbSplit: ["ずらす量", "向き"]
        case .blockNoise: ["ずらす量", "帯の数", "ずれる帯の割合"]
        case .bpmFlash: ["強さ", "戻る速さ"]
        case .bpmZoom: ["強さ", "戻る速さ"]
        case .quake: ["量", "戻る速さ"]
        case .tremor: ["量", "向き（横 / 縦 / 円）", "細かさ（1 拍に 4 / 8 / 16 回）"]
        case .slide: ["何拍ごとか（1 / 2 / 4）", "向き（横 / 縦）", "動く速さ（パッと〜なめらか）"]
        case .splitter: ["何拍ごとか（1 / 2 / 4）", "いちばん細かい分け方（2×2 / 3×3 / 4×4）"]
        case .stretch: ["量", "戻る速さ", "向き（横 / 縦 / 交互）"]
        case .rotationZoom: ["回る量", "大きくなる量", "戻る速さ"]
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
        case .bpmBump: EffectParameters(x: 0.5, y: 0.5, z: 0.5)
        case .bpmStrobe: EffectParameters(x: 0, y: 0.5, z: 0.5)
        // 大きさ 35%、速さ 画面の幅の 20% / 秒、色の変化 あり
        case .logoBounce: EffectParameters(x: 0.25, y: 0.15 / 0.55, z: 0.5)
        case .posterize: EffectParameters(x: 0.2, y: 0.5, z: 0.5)
        case .thermal, .xRay, .comic: EffectParameters(x: 0.5, y: 0.5, z: 0.5)
        case .vignette: EffectParameters(x: 0.8, y: 0.6, z: 0.5)
        case .bloom: EffectParameters(x: 0.4, y: 0.5, z: 0.5)
        case .motionBlur: EffectParameters(x: 0.3, y: 0, z: 0.5)
        case .twirl: EffectParameters(x: 0.5, y: 0.5, z: 0.75)
        case .bulge: EffectParameters(x: 0.5, y: 0.5, z: 0.8)
        case .crystallize: EffectParameters(x: 0.3, y: 0.5, z: 0.5)
        case .halftone: EffectParameters(x: 0.2, y: 0.25, z: 0.5)
        case .triangleKaleidoscope: EffectParameters(x: 0.5, y: 0.5, z: 0.4)
        case .edges: EffectParameters(x: 0.3, y: 0.5, z: 0.5)
        case .rgbSplit: EffectParameters(x: 0.3, y: 0, z: 0.5)
        case .blockNoise: EffectParameters(x: 0.4, y: 0.4, z: 0.4)
        case .bpmFlash: EffectParameters(x: 0.6, y: 0.5, z: 0.5)
        case .bpmZoom: EffectParameters(x: 0.6, y: 0.5, z: 0.5)
        case .quake: EffectParameters(x: 0.6, y: 0.5, z: 0.5)
        // 横、1 拍に 8 回
        case .tremor: EffectParameters(x: 0.5, y: 0, z: 0.5)
        // 1 拍ごと、横、少しなめらか
        case .slide: EffectParameters(x: 0, y: 0, z: 0.3)
        // 1 拍ごと、いちばん細かいのは 3×3
        case .splitter: EffectParameters(x: 0, y: 0.5, z: 0.5)
        // 拍ごとに交互
        case .stretch: EffectParameters(x: 0.5, y: 0.5, z: 0.9)
        case .rotationZoom: EffectParameters(x: 0.5, y: 0.4, z: 0.5)
        }
    }

    /// エフェクトをかける。戻り値は `image.extent` と同じ範囲に切り抜いてある。
    func apply(to image: CIImage, parameters p: EffectParameters, context: EffectContext = .none) -> CIImage {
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
        case .bpmBump: bpmBump(image, p, beat: context.beat)
        case .bpmStrobe: bpmStrobe(image, p, beat: context.beat)
        case .logoBounce: logoBounce(image, p, time: context.time ?? 0, contentRect: context.contentRect)
        case .posterize: posterize(image, p)
        case .thermal: thermal(image)
        case .xRay: xRay(image)
        case .comic: comic(image)
        case .vignette: vignette(image, p)
        case .bloom: bloom(image, p)
        case .motionBlur: motionBlur(image, p)
        case .twirl: twirl(image, p)
        case .bulge: bulge(image, p)
        case .crystallize: crystallize(image, p)
        case .halftone: halftone(image, p)
        case .triangleKaleidoscope: triangleKaleidoscope(image, p)
        case .edges: edges(image, p)
        case .rgbSplit: rgbSplit(image, p)
        case .blockNoise: blockNoise(image, p, time: context.time ?? 0)
        case .bpmFlash: bpmFlash(image, p, beat: context.beat)
        case .bpmZoom: bpmZoom(image, p, beat: context.beat)
        case .quake: quake(image, p, beat: context.beat)
        case .tremor: tremor(image, p, beat: context.beat)
        case .slide: slide(image, p, beat: context.beat)
        case .splitter: splitter(image, p, beat: context.beat)
        case .stretch: stretch(image, p, beat: context.beat)
        case .rotationZoom: rotationZoom(image, p, beat: context.beat)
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

    /// 拍の頭で大きくなり、拍の間に元の大きさへ戻る。拍がないときは何もしない。
    private func bpmBump(_ image: CIImage, _ p: EffectParameters, beat: Double?) -> CIImage? {
        guard let beat else { return image }
        let scale = Self.bumpScale(beat: beat, amount: p.x, speed: p.y)
        let extent = image.extent
        let transform = CGAffineTransform(translationX: -extent.midX, y: -extent.midY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: extent.midX, y: extent.midY))
        return image.transformed(by: transform)
    }

    /// 拍に合わせて表示 / 非表示を切り替える。非表示のときは透明（オーバーレイなら消え、デッキなら黒くなる）。
    private func bpmStrobe(_ image: CIImage, _ p: EffectParameters, beat: Double?) -> CIImage? {
        guard let beat else { return image }
        return Self.strobeVisible(beat: beat, x: p.x) ? image : CIImage.clear.cropped(to: image.extent)
    }

    /// 小さくして斜め 45° に動かし、画面の端で跳ね返らせる。空いた所は透明。
    /// 端に当たるたびに色相をずらす（Z が 0 なら変えない）。
    /// 絵がある範囲（`contentRect`）が分かる素材（文字・ロゴ・名札）は、その範囲だけを元の大きさのまま動かし、
    /// 絵の端が画面の端に当たって跳ね返るようにする（「大きさ」は使わない）。
    private func logoBounce(_ image: CIImage, _ p: EffectParameters, time: TimeInterval, contentRect: CGRect?) -> CIImage? {
        let extent = image.extent
        if let contentRect, !contentRect.isEmpty {
            let layout = Self.logoBounceContentLayout(time: time, canvas: extent.size, content: contentRect.size, speed: p.y)
            var moved = image
                .cropped(to: contentRect)
                .transformed(by: CGAffineTransform(
                    translationX: extent.minX + layout.origin.x - contentRect.minX,
                    y: extent.minY + layout.origin.y - contentRect.minY
                ))
            if let hue = Self.logoBounceTintHue(bounces: layout.bounces, amount: p.z) {
                moved = Self.tint(moved, with: Self.color(hue: hue))
            }
            return moved.composited(over: CIImage.clear.cropped(to: extent))
        }
        let layout = Self.logoBounceLayout(time: time, canvas: extent.size, size: p.x, speed: p.y)
        var moved = image
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: layout.scale, y: layout.scale))
            .transformed(by: CGAffineTransform(
                translationX: extent.minX + layout.origin.x,
                y: extent.minY + layout.origin.y
            ))
        // 白・黒・灰色の素材（ロゴや文字）でも色が変わるよう、色相を回すのではなく、
        // 明るさだけを残して 1 色で塗り替える（跳ね返るロゴのスクリーンセーバーと同じ見た目）
        if let hue = Self.logoBounceTintHue(bounces: layout.bounces, amount: p.z) {
            moved = Self.tint(moved, with: Self.color(hue: hue))
        }
        return moved.composited(over: CIImage.clear.cropped(to: extent))
    }

    /// ロゴバウンスの位置と大きさ。`origin` は小さくした素材の左下（枠の左下が原点）、`bounces` は端に当たった回数。
    /// 毎フレーム足していくのではなく経過時間から求めるので、フレームを飛ばしても動きがずれない。
    static func logoBounceLayout(time: TimeInterval, canvas: CGSize, size: Double, speed: Double) -> (origin: CGPoint, scale: CGFloat, bounces: Int) {
        let scale = CGFloat(0.2 + 0.6 * min(max(size, 0), 1))
        let moving = CGSize(width: canvas.width * scale, height: canvas.height * scale)
        let motion = logoBounceContentLayout(time: time, canvas: canvas, content: moving, speed: speed)
        return (motion.origin, scale, motion.bounces)
    }

    /// 大きさ `content` の絵を動かすときの位置（絵の左下。枠の左下が原点）と、端に当たった回数。
    /// 絵が枠より大きい向きには動かさない
    static func logoBounceContentLayout(time: TimeInterval, canvas: CGSize, content: CGSize, speed: Double) -> (origin: CGPoint, bounces: Int) {
        let pixelsPerSecond = canvas.width * CGFloat(0.05 + 0.55 * min(max(speed, 0), 1))
        let distance = pixelsPerSecond * CGFloat(max(time, 0))
        let rangeX = max(canvas.width - content.width, 0)
        let rangeY = max(canvas.height - content.height, 0)
        // 縦と横で始まりの位置をずらして、角から動き出さないようにする
        let x = bounce(distance + rangeX * 0.3, range: rangeX)
        let y = bounce(distance + rangeY * 0.6, range: rangeY)
        return (CGPoint(x: x.position, y: y.position), x.hits + y.hits)
    }

    /// かけても絵の形と位置が変わらない（色・明るさだけを変える）エフェクトか
    var preservesLayout: Bool {
        switch self {
        case .colorControls, .hueRotate, .invert, .monochrome, .twoTone, .posterize,
             .thermal, .xRay, .comic, .vignette, .bpmStrobe, .bpmFlash:
            true
        case .blur, .zoomBlur, .pixellate, .kaleidoscope, .mirror, .bpmBump, .logoBounce,
             .bloom, .motionBlur, .twirl, .bulge, .crystallize, .halftone, .triangleKaleidoscope,
             .edges, .rgbSplit, .blockNoise, .bpmZoom,
             .quake, .tremor, .slide, .splitter, .stretch, .rotationZoom:
            false
        }
    }

    /// 0〜range を一定の速さで往復するときの位置と、端に当たった回数
    private static func bounce(_ distance: CGFloat, range: CGFloat) -> (position: CGFloat, hits: Int) {
        guard range > 0 else { return (0, 0) }
        let hits = Int((distance / range).rounded(.down))
        let within = distance - CGFloat(hits) * range
        // 偶数回当たったあとは行き、奇数回のあとは戻り
        return (hits.isMultiple(of: 2) ? within : range - within, hits)
    }

    /// ロゴバウンスで塗る色の色相（0〜1。0 が赤）。端に当たるたびに「色の変化」の半分だけ進める。
    /// 「色の変化」が 0 なら nil（塗らずに元の色のまま）
    static func logoBounceTintHue(bounces: Int, amount: Double) -> Double? {
        let step = 0.5 * min(max(amount, 0), 1)
        guard step > 0 else { return nil }
        let hue = Double(bounces) * step
        return hue - hue.rounded(.down)
    }

    /// 明るさだけを残して、`color` の 1 色で塗る。白はちょうど `color` になり、不透明度は変えない。
    /// 明るさには R・G・B の一番大きい値を使う（輝度だとピンクや青のロゴが暗い色になるため）
    static func tint(_ image: CIImage, with color: CIColor) -> CIImage {
        let brightest = CIFilter.maximumComponent()
        brightest.inputImage = image
        let gray = brightest.outputImage ?? image
        let filter = CIFilter.colorMatrix()
        filter.inputImage = gray
        filter.rVector = CIVector(x: color.red, y: 0, z: 0, w: 0)
        filter.gVector = CIVector(x: 0, y: color.green, z: 0, w: 0)
        filter.bVector = CIVector(x: 0, y: 0, z: color.blue, w: 0)
        filter.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        return filter.outputImage ?? image
    }

    /// BPM バンプの大きさ。拍の頭で 1 + 量（最大 30%）、そこから指数関数で 1 に戻る。
    static func bumpScale(beat: Double, amount: Double, speed: Double) -> CGFloat {
        let phase = beat - beat.rounded(.down)
        let maxGrow = 0.3 * min(max(amount, 0), 1)
        let decay = 2 + 10 * min(max(speed, 0), 1)
        return CGFloat(1 + maxGrow * exp(-decay * phase))
    }

    /// BPM ストロボで何拍ごとに切り替えるか（X: 0〜1 を 1 / 2 / 4 拍に割り当てる）
    static func strobeBeats(x: Double) -> Int {
        let choices = [1, 2, 4]
        let index = min(Int(min(max(x, 0), 1) * Double(choices.count)), choices.count - 1)
        return choices[index]
    }

    /// BPM ストロボで表示するか。区切りの前半は表示、後半は非表示。
    static func strobeVisible(beat: Double, x: Double) -> Bool {
        let length = Double(strobeBeats(x: x))
        let phase = (beat / length) - (beat / length).rounded(.down)
        return phase < 0.5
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
