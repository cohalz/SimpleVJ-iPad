import Foundation
import Observation
import QuartzCore

/// BPM（タップテンポ・微調整・Restart）と、A/B の自動切り替えを受け持ち、計画を Renderer に渡す。
/// クロスフェーダーの値そのものはレンダースレッドがフレームごとに求めるので、ここでは計画だけを持つ。
@MainActor
@Observable
final class TempoController {
    static let bpmStep: Double = 1

    private(set) var clock: BeatClock

    /// 自動切り替えの方法。Stop 以外にすると、いまの映像の側から切り替えを始める。
    var mode: AutoSwitchMode = .stop {
        didSet {
            guard mode != oldValue else { return }
            modeDidChange(from: oldValue)
        }
    }

    /// 何拍ごとに A/B を入れ替えるか（SwitchDuration）
    var beatsPerSwitch: Int = 4 {
        didSet {
            if !AutoSwitchPlan.beatsPerSwitchChoices.contains(beatsPerSwitch) { beatsPerSwitch = 4 }
            realignKeepingCurrentSide()
        }
    }

    private(set) var parity = 0

    @ObservationIgnored private var tapTempo = TapTempo()
    @ObservationIgnored private let renderer: Renderer?
    @ObservationIgnored private weak var mix: MixController?
    @ObservationIgnored private let now: () -> TimeInterval

    init(
        renderer: Renderer?,
        mix: MixController?,
        bpm: Double = 120,
        now: @escaping () -> TimeInterval = { CACurrentMediaTime() }
    ) {
        self.renderer = renderer
        self.mix = mix
        self.now = now
        clock = BeatClock(bpm: bpm, origin: now())
        push()
    }

    var bpm: Double { clock.bpm }

    /// 自動切り替えの計画。Stop のときは nil。
    var plan: AutoSwitchPlan? {
        guard mode != .stop else { return nil }
        return AutoSwitchPlan(clock: clock, mode: mode, beatsPerSwitch: beatsPerSwitch, parity: parity)
    }

    /// いまのクロスフェーダーの値（自動切り替え中は計画から求めた値）。画面の表示に使う。
    func currentCrossfade(at time: TimeInterval? = nil) -> Double {
        plan?.crossfade(at: time ?? now()) ?? mix?.crossfade ?? 0
    }

    func beatInBar(at time: TimeInterval? = nil) -> Int {
        clock.beatInBar(at: time ?? now())
    }

    // MARK: - BPM

    /// TAP ボタン。2 回目のタップから BPM を変える。
    func tap() {
        let time = now()
        guard let bpm = tapTempo.tap(at: time) else { return }
        clock.setBPM(bpm, at: time)
        push()
    }

    /// − / ＋ ボタン
    func nudge(by delta: Double) {
        clock.setBPM(clock.bpm + delta, at: now())
        push()
    }

    /// 押した瞬間を 1 拍目にする
    func restart() {
        let current = currentCrossfade()
        clock.restart(at: now())
        parity = AutoSwitchPlan.parity(matching: current, clock: clock, beatsPerSwitch: beatsPerSwitch, at: now())
        push()
    }

    // MARK: - 手の操作

    /// クロスフェーダーやカットを手で触る前に呼ぶ。自動切り替え中なら、いまの位置で止めて Stop に戻す。
    func stopForManualControl() {
        guard mode != .stop else { return }
        mode = .stop
    }

    // MARK: - 内部

    private func modeDidChange(from oldMode: AutoSwitchMode) {
        let time = now()
        if oldMode == .stop {
            // いまの映像の側から切り替えを始める
            parity = AutoSwitchPlan.parity(matching: mix?.crossfade ?? 0, clock: clock, beatsPerSwitch: beatsPerSwitch, at: time)
        } else if mode == .stop {
            // 止めた時点の位置をクロスフェーダーに残す（手で触ったときに映像が飛ばないように）
            let oldPlan = AutoSwitchPlan(clock: clock, mode: oldMode, beatsPerSwitch: beatsPerSwitch, parity: parity)
            if let value = oldPlan.crossfade(at: time) {
                mix?.crossfade = value
            }
        }
        push()
    }

    private func realignKeepingCurrentSide() {
        if mode != .stop {
            let current = mix?.crossfade ?? 0
            parity = AutoSwitchPlan.parity(matching: current, clock: clock, beatsPerSwitch: beatsPerSwitch, at: now())
        }
        push()
    }

    private func push() {
        let plan = plan
        let clock = clock
        renderer?.updateState { state in
            state.autoSwitch = plan
            // 拍に合わせて動くエフェクトは、自動切り替えが Stop でも拍を使う
            state.beatClock = clock
        }
    }
}
