import CoreImage

/// デッキに読み込んだ素材。レンダースレッドから毎フレーム呼ばれる。
protocol FrameSource: Sendable {
    /// `time`（レンダーループ開始からの秒数）のフレームを返す。まだ用意できていなければ nil。
    func frame(at time: TimeInterval) -> CIImage?
}

/// エフェクト 1 段分。チェーンの中で前の段の出力を受け取って加工する。
protocol ImageEffect: Sendable {
    func apply(to image: CIImage) -> CIImage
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

    /// `hostTime`（CACurrentMediaTime）に描くときのクロスフェーダーの値
    func effectiveCrossfade(at hostTime: TimeInterval) -> Double {
        autoSwitch?.crossfade(at: hostTime) ?? crossfade
    }

    var masterEffects: [any ImageEffect] = []
    /// マスター出力の明るさ。0 で真っ黒（ブラックアウト）、1 でそのまま。
    var masterBrightness: Double = 1
}
