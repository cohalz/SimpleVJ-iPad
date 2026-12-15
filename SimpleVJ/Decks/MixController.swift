import Foundation
import Observation

/// A/B のミックスとマスター出力の明るさを受け持ち、結果を Renderer に渡す。
@MainActor
@Observable
final class MixController {
    /// クロスフェーダーの位置。0 でデッキ A だけ、1 でデッキ B だけ。
    var crossfade: Double = 0 {
        didSet {
            let clamped = Self.clamp(crossfade)
            if clamped != crossfade { crossfade = clamped }
            pushToRenderer()
        }
    }

    /// マスター出力の明るさ。0〜1。
    var masterBrightness: Double = 1 {
        didSet {
            let clamped = Self.clamp(masterBrightness)
            if clamped != masterBrightness { masterBrightness = clamped }
            pushToRenderer()
        }
    }

    /// ブラックアウト中は明るさの設定にかかわらず真っ黒にする（解除すると元の明るさに戻る）
    var isBlackout = false {
        didSet { pushToRenderer() }
    }

    @ObservationIgnored private let renderer: Renderer?
    /// BPM の自動切り替え。手で操作したら止める。
    @ObservationIgnored weak var tempo: TempoController?

    init(renderer: Renderer?) {
        self.renderer = renderer
        pushToRenderer()
    }

    /// 実際に出力にかかる明るさ
    var effectiveBrightness: Double {
        isBlackout ? 0 : masterBrightness
    }

    /// カット切り替え。A 寄りなら B だけに、B 寄りなら A だけに一発で切り替える。
    /// 自動切り替え中なら止めて、いま映っている側から切り替える。
    func cut() {
        prepareManualControl()
        crossfade = crossfade < 0.5 ? 1 : 0
    }

    /// クロスフェーダーを手で動かす（スライダー・プレビューのドラッグ）。自動切り替え中なら止める。
    func setCrossfadeManually(_ value: Double) {
        prepareManualControl()
        crossfade = value
    }

    /// 手で操作する前に呼ぶ。自動切り替えを止め、止めた位置を crossfade に残す。
    func prepareManualControl() {
        tempo?.stopForManualControl()
    }

    func toggleBlackout() {
        isBlackout.toggle()
    }

    /// プレビューを横にドラッグしたときのクロスフェーダーの位置。
    /// プレビューの幅いっぱいのドラッグで、A から B まで動く。
    nonisolated static func crossfade(from start: Double, dragWidth: Double, previewWidth: Double) -> Double {
        guard previewWidth > 0 else { return clamp(start) }
        return clamp(start + dragWidth / previewWidth)
    }

    private nonisolated static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }

    private func pushToRenderer() {
        let crossfade = crossfade
        let brightness = effectiveBrightness
        renderer?.updateState { state in
            state.crossfade = crossfade
            state.masterBrightness = brightness
        }
    }
}
