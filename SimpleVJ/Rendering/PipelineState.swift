import CoreImage

/// デッキに読み込んだ素材。レンダースレッドから毎フレーム呼ばれる。
protocol FrameSource: Sendable {
    /// `time`（レンダーループ開始からの秒数）のフレームを返す。まだ用意できていなければ nil。
    func frame(at time: TimeInterval) -> CIImage?
    /// 絵がある範囲（フレームの座標。左下が原点）。分かる素材（文字・ロゴ・名札）だけが返す
    var contentBounds: CGRect? { get }
    /// 拍の位置も使うフレーム（拍に合わせて動く素材が実装する）。`beat` は BPM の時計がないとき nil
    func frame(at time: TimeInterval, beat: Double?) -> CIImage?
}

extension FrameSource {
    /// 拍を使わない素材（動画・画像・文字・ロゴ）は、時刻だけで決まるフレームを返す
    func frame(at time: TimeInterval, beat: Double?) -> CIImage? {
        frame(at: time)
    }

    /// 動画・画像・生成した映像は、絵がある範囲が分からない
    var contentBounds: CGRect? { nil }
}

/// 絵がある範囲を求める手伝い
enum ContentBounds {
    /// UIKit の座標（左上が原点、下向きが +y）の枠を、Core Image の座標（左下が原点）に直し、
    /// 字形のはみ出し（斜体の端など）が切れないよう、まわりを少し広げる。画像の外には出さない。
    static func fromTopLeft(_ rect: CGRect, imageSize: CGSize, paddingRatio: CGFloat = 0.02) -> CGRect? {
        guard rect.width > 0, rect.height > 0, imageSize.width > 0, imageSize.height > 0 else { return nil }
        let flipped = CGRect(x: rect.minX, y: imageSize.height - rect.maxY, width: rect.width, height: rect.height)
        let padding = min(imageSize.width, imageSize.height) * paddingRatio
        let bounds = flipped.insetBy(dx: -padding, dy: -padding)
            .intersection(CGRect(origin: .zero, size: imageSize))
            .integral
        return bounds.isNull || bounds.isEmpty ? nil : bounds
    }
}

/// エフェクトをかけるときの情報（拍に合わせて動くエフェクトが使う）
struct EffectContext: Sendable {
    /// いまの拍の位置（1 拍目の頭からの拍数）。BPM の時計がないときは nil
    var beat: Double?
    /// 再生の経過時間（秒）。時間で動くエフェクト（ロゴバウンスなど）が使う
    var time: TimeInterval?
    /// 絵がある範囲（処理解像度の枠の座標）。文字・ロゴ・名札のときだけあり、ロゴバウンスがこの範囲だけを動かす。
    /// 形や位置を変えるエフェクトをかけたあとはずれるので、描画側が nil にする
    var contentRect: CGRect?

    init(beat: Double? = nil, time: TimeInterval? = nil, contentRect: CGRect? = nil) {
        self.beat = beat
        self.time = time
        self.contentRect = contentRect
    }

    static let none = EffectContext()
}

/// エフェクト 1 段分。チェーンの中で前の段の出力を受け取って加工する。
protocol ImageEffect: Sendable {
    /// かけても絵の形と位置が変わらない（色だけを変える）か。変わるなら、そのあとの段には絵がある範囲を渡さない
    var preservesLayout: Bool { get }
    func apply(to image: CIImage) -> CIImage
    /// 拍などの情報を使うエフェクトはこちらを実装する
    func apply(to image: CIImage, context: EffectContext) -> CIImage
}

extension ImageEffect {
    var preservesLayout: Bool { false }

    func apply(to image: CIImage, context: EffectContext) -> CIImage {
        apply(to: image)
    }
}

/// オーバーレイの 1 枚分。素材・その素材だけにかけるエフェクト・表示 / 非表示・不透明度を持つ。
struct OverlayLayer: Sendable {
    /// レイヤーの枚数
    static let count = 3

    var source: (any FrameSource)?
    var effects: [any ImageEffect] = []
    var visible = true
    /// 不透明度（0〜1）
    var opacity: Double = 1
}

/// 1 フレームを描くのに必要な状態。UI が書き換え、レンダースレッドが毎フレーム写しを取って使う。
struct PipelineState: Sendable {
    var resolution: ProcessingResolution = .hd720

    var deckA: (any FrameSource)?
    var deckB: (any FrameSource)?
    var deckAEffects: [any ImageEffect] = []
    var deckBEffects: [any ImageEffect] = []

    /// クロスフェーダーの位置。0 でデッキ A だけ、1 でデッキ B だけ。
    var crossfade: Double = 0
    /// BPM に合わせた自動切り替え。あるときは crossfade の代わりに、フレームの時刻から求めた値を使う。
    var autoSwitch: AutoSwitchPlan?
    /// BPM の時計（拍に合わせて動くエフェクトが使う）
    var beatClock: BeatClock?
    /// このフレームの拍の位置。レンダースレッドがフレームごとに beatClock から求めて入れる
    var currentBeat: Double?

    /// オーバーレイのレイヤー（A/B を混ぜた映像の上に、1 → 2 → 3 の順に重ねる）
    var overlays: [OverlayLayer] = Array(repeating: OverlayLayer(), count: OverlayLayer.count)

    /// `hostTime`（CACurrentMediaTime）に描くときのクロスフェーダーの値
    func effectiveCrossfade(at hostTime: TimeInterval) -> Double {
        autoSwitch?.crossfade(at: hostTime) ?? crossfade
    }

    var masterEffects: [any ImageEffect] = []
    /// マスター出力の明るさ。0 で真っ黒（ブラックアウト）、1 でそのまま。
    var masterBrightness: Double = 1
}
